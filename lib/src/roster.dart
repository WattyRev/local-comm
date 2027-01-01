import 'dart:math';

class RoomPeer {
  const RoomPeer({
    required this.id,
    required this.name,
    this.muted = true,
    this.canSpeak = true,
  });

  final String id;
  final String name;
  final bool muted;
  final bool canSpeak;

  Map<String, Object> toJson() => {
    'peerId': id,
    'name': name,
    'muted': muted,
    'canSpeak': canSpeak,
  };
}

enum JoinFailure { badCode, badName }

class JoinOutcome {
  const JoinOutcome.ok(this.peersBefore) : failure = null;

  const JoinOutcome.fail(this.failure) : peersBefore = const [];

  final JoinFailure? failure;
  final List<RoomPeer> peersBefore;

  bool get joined => failure == null;
}

/// Membership rules for one voice room. The signaling server is the only
/// enforcer; this class stays free of sockets so the rules can be tested.
class RoomRoster {
  RoomRoster({this.hostId});

  /// The host always keeps permission to speak.
  final String? hostId;

  final Map<String, String> _names = {};
  final Set<String> _muted = {};

  /// Per-person exceptions to [everyoneCanSpeak]. These outlive [leave] so
  /// rejoining does not undo the host's decision.
  final Map<String, bool> _speakOverrides = {};

  /// Connection id -> the stable client id a browser sends with every join.
  /// Browsers mint a new connection id per join (so app links re-form),
  /// while their client id persists across refreshes; speaking decisions
  /// key on the stable id when there is one.
  final Map<String, String> _clientIds = {};
  bool _everyoneCanSpeak = true;
  String? _musicSharer;

  /// The one person sharing music, if anyone is.
  String? get musicSharer => _musicSharer;

  /// The room-wide setting, which also applies to people who join later.
  bool get everyoneCanSpeak => _everyoneCanSpeak;

  bool canSpeak(String peerId) =>
      peerId == hostId ||
      (_speakOverrides[_identityOf(peerId)] ?? _everyoneCanSpeak);

  String _identityOf(String peerId) => _clientIds[peerId] ?? peerId;

  void _rememberClient(String peerId, String? clientId) {
    if (clientId == null) return;
    final trimmed = clientId.trim();
    if (trimmed.isEmpty || trimmed.length > 64) return;
    _clientIds[peerId] = trimmed;
  }

  /// Revoking also mutes. Restoring leaves the person muted.
  /// Returns whether the permission changed.
  bool setCanSpeak(String peerId, bool allowed) {
    if (peerId == hostId ||
        !_names.containsKey(peerId) ||
        canSpeak(peerId) == allowed) {
      return false;
    }
    _speakOverrides[_identityOf(peerId)] = allowed;
    if (!allowed) {
      stopMusic(peerId);
      _muted.add(peerId);
    }
    return true;
  }

  /// Applies to everyone but the host and clears individual exceptions.
  /// Returns the ids of the people in the room whose permission changed.
  List<String> setEveryoneCanSpeak(bool allowed) {
    final changed = [
      for (final id in _names.keys)
        if (id != hostId && canSpeak(id) != allowed) id,
    ];
    _everyoneCanSpeak = allowed;
    _speakOverrides.clear();
    if (!allowed) {
      changed.forEach(stopMusic);
      _muted.addAll(changed);
    }
    return changed;
  }

  List<RoomPeer> get peers => [
    for (final entry in _names.entries)
      RoomPeer(
        id: entry.key,
        name: entry.value,
        muted: _muted.contains(entry.key),
        canSpeak: canSpeak(entry.key),
      ),
  ];

  int get length => _names.length;

  bool setMuted(String peerId, bool muted) {
    if (!_names.containsKey(peerId)) {
      return false;
    }
    if (!muted && !canSpeak(peerId)) {
      return false;
    }
    if (muted) {
      _muted.add(peerId);
    } else {
      _muted.remove(peerId);
    }
    return true;
  }

  /// Only one person can share at a time, and only with permission to speak.
  bool startMusic(String peerId) {
    if (!_names.containsKey(peerId) || !canSpeak(peerId)) {
      return false;
    }
    _musicSharer ??= peerId;
    return _musicSharer == peerId;
  }

  /// Returns whether [peerId] had been sharing.
  bool stopMusic(String peerId) {
    if (_musicSharer != peerId) {
      return false;
    }
    _musicSharer = null;
    return true;
  }

  /// [expectedCode] is null for an open room, where any code is accepted.
  JoinOutcome join({
    required String peerId,
    required String name,
    required String code,
    required String? expectedCode,
    String? clientId,
  }) {
    final trimmed = normalizeName(name);
    if (trimmed == null) {
      return const JoinOutcome.fail(JoinFailure.badName);
    }
    if (expectedCode != null && code != expectedCode) {
      return const JoinOutcome.fail(JoinFailure.badCode);
    }
    _rememberClient(peerId, clientId);
    if (_names.containsKey(peerId)) {
      return JoinOutcome.ok(peers.where((peer) => peer.id != peerId).toList());
    }
    final existing = peers;
    _names[peerId] = trimmed;
    _muted.add(peerId);
    return JoinOutcome.ok(existing);
  }

  RoomPeer? leave(String peerId) {
    stopMusic(peerId);
    final name = _names.remove(peerId);
    final muted = _muted.remove(peerId);
    if (name == null) {
      _clientIds.remove(peerId);
      return null;
    }
    final peer = RoomPeer(
      id: peerId,
      name: name,
      muted: muted,
      canSpeak: canSpeak(peerId),
    );
    _clientIds.remove(peerId);
    return peer;
  }
}

String? normalizeName(String raw) {
  final name = raw.trim();
  if (name.isEmpty) {
    return null;
  }
  if (name.length <= 24) {
    return name;
  }
  return name.substring(0, 24);
}

String newPeerId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  return bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}

String newRoomCode() {
  final random = Random.secure();
  return List.generate(4, (_) => random.nextInt(10)).join();
}

bool isRoomCode(String code) => RegExp(r'^\d{4}$').hasMatch(code);
