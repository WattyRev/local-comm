import 'dart:math';

class RoomPeer {
  const RoomPeer({required this.id, required this.name});

  final String id;
  final String name;

  Map<String, String> toJson() => {'peerId': id, 'name': name};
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
  final Map<String, String> _names = {};

  List<RoomPeer> get peers => [
    for (final entry in _names.entries)
      RoomPeer(id: entry.key, name: entry.value),
  ];

  int get length => _names.length;

  JoinOutcome join({
    required String peerId,
    required String name,
    required String code,
    required String expectedCode,
  }) {
    final trimmed = normalizeName(name);
    if (trimmed == null) {
      return const JoinOutcome.fail(JoinFailure.badName);
    }
    if (code != expectedCode) {
      return const JoinOutcome.fail(JoinFailure.badCode);
    }
    if (_names.containsKey(peerId)) {
      return JoinOutcome.ok(peers.where((peer) => peer.id != peerId).toList());
    }
    final existing = peers;
    _names[peerId] = trimmed;
    return JoinOutcome.ok(existing);
  }

  RoomPeer? leave(String peerId) {
    final name = _names.remove(peerId);
    if (name == null) {
      return null;
    }
    return RoomPeer(id: peerId, name: name);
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
