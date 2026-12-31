import 'dart:async';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/foundation.dart';

import 'call_service.dart';
import 'discovery.dart';
import 'hotspot.dart';
import 'lan_candidates.dart';
import 'mesh.dart';
import 'permissions.dart';
import 'protocol.dart';
import 'roster.dart';
import 'signaling_client.dart';
import 'signaling_server.dart';

class PeerStatus {
  const PeerStatus({
    required this.id,
    required this.name,
    required this.link,
    required this.muted,
    required this.speaking,
    this.canSpeak = true,
  });

  final String id;
  final String name;
  final String link;
  final bool muted;
  final bool speaking;
  final bool canSpeak;
}

class CallSession extends ChangeNotifier {
  final String selfId = newPeerId();

  String? code;
  int? port;
  bool isHost = false;
  bool muted = true;

  /// False while the host has revoked this person's permission to speak.
  bool canSpeak = true;
  AudioOutput _audioOutput = AudioOutput.speaker;
  AudioOutput? _connectedHeadset;
  bool busy = false;
  String? error;
  String? notice;
  List<String> addresses = const [];
  HotspotCredentials? hotspot;
  bool hotspotRunning = false;

  final Map<String, String> _names = {};
  final Set<String> _mutedPeers = {};
  final Set<String> _revokedPeers = {};
  SignalingServer? _server;
  SignalingClient? _client;
  BonsoirBroadcast? _broadcast;
  VoiceMesh? _mesh;
  bool _left = false;

  List<PeerStatus> get peers => [
    for (final entry in _names.entries)
      PeerStatus(
        id: entry.key,
        name: entry.value,
        link: _mesh?.linkLabel(entry.key) ?? 'Connecting',
        muted: _mutedPeers.contains(entry.key),
        canSpeak: !_revokedPeers.contains(entry.key),
        speaking:
            !_mutedPeers.contains(entry.key) &&
            (_mesh?.isSpeaking(entry.key) ?? false),
      ),
  ];

  int get people => _names.length + (_client == null ? 0 : 1);

  Future<bool> host(String rawName) {
    return _enter(rawName, asHost: true);
  }

  Future<bool> join({
    required String rawName,
    required String host,
    required int port,
    required String code,
  }) {
    return _enter(rawName, asHost: false, host: host, port: port, code: code);
  }

  Future<bool> _enter(
    String rawName, {
    required bool asHost,
    String? host,
    int? port,
    String? code,
  }) async {
    final name = normalizeName(rawName);
    if (name == null) {
      error = 'Enter your name.';
      notifyListeners();
      return false;
    }
    if (!asHost && !isRoomCode(code ?? '')) {
      error = 'The room code is 4 digits.';
      notifyListeners();
      return false;
    }
    busy = true;
    error = null;
    notice = null;
    _left = false;
    notifyListeners();
    try {
      if (!await AppPermissions.ensureCall()) {
        error = 'Microphone permission is required.';
        return false;
      }
      if (!await CallService.start()) {
        notice = 'The call may stop when the screen locks.';
      }
      final String roomCode;
      final String hostAddress;
      final int hostPort;
      if (asHost) {
        roomCode = newRoomCode();
        final server = await SignalingServer.start(
          code: roomCode,
          hostId: selfId,
        );
        _server = server;
        hostAddress = '127.0.0.1';
        hostPort = server.port;
        addresses = await LanCandidates.localPrivateIpv4();
        try {
          _broadcast = await advertiseRoom(name: name, port: hostPort);
        } catch (_) {
          notice =
              'Nearby phones may not see this room. Share the address below.';
        }
        isHost = true;
      } else {
        roomCode = code!;
        hostAddress = host!;
        hostPort = port!;
        isHost = false;
      }
      this.port = hostPort;
      await _connect(
        name: name,
        host: hostAddress,
        port: hostPort,
        code: roomCode,
      );
      this.code = roomCode;
      return true;
    } catch (caught) {
      error = _message(caught);
      await _shutdown();
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> _connect({
    required String name,
    required String host,
    required int port,
    required String code,
  }) async {
    final mesh = VoiceMesh(
      selfId: selfId,
      sendSignal: (remoteId, payload) {
        _client?.send({
          'type': Protocol.signal,
          'to': remoteId,
          'payload': payload,
        });
      },
      onChanged: notifyListeners,
    );
    await mesh.start();
    _mesh = mesh;
    final client = await SignalingClient.connect(host: host, port: port);
    _client = client;
    final joined = Completer<void>();
    client.listen(
      onMessage: (message) {
        unawaited(_onMessage(message, joined));
      },
      onDone: () {
        if (_left) {
          return;
        }
        if (!joined.isCompleted) {
          joined.completeError(StateError('The room closed the connection.'));
          return;
        }
        error = 'The room connection closed.';
        notifyListeners();
      },
    );
    client.send({
      'type': Protocol.join,
      'peerId': selfId,
      'name': name,
      'code': code,
    });
    await joined.future.timeout(const Duration(seconds: 8));
  }

  Future<void> _onMessage(
    Map<String, dynamic> message,
    Completer<void> joined,
  ) async {
    switch (message['type']) {
      case Protocol.joined:
        if (message['canSpeak'] == false) {
          await _setSelfCanSpeak(false);
        }
        final peers = message['peers'];
        if (peers is List) {
          // Record everyone before opening links, so permission changes that
          // arrive while links are opening are not dropped.
          final ids = <String>[];
          for (final raw in peers) {
            if (raw is! Map) {
              continue;
            }
            final id = raw['peerId'];
            final name = raw['name'];
            if (id is String && name is String) {
              _recordPeer(id, name, raw);
              ids.add(id);
            }
          }
          for (final id in ids) {
            if (_names.containsKey(id)) {
              await _mesh?.addPeer(id);
            }
          }
        }
        if (!joined.isCompleted) {
          joined.complete();
        }
        notifyListeners();
      case Protocol.error:
        if (!joined.isCompleted) {
          joined.completeError(StateError(_reason(message['reason'])));
        }
      case Protocol.peerJoined:
        final id = message['peerId'];
        final name = message['name'];
        if (id is String && name is String) {
          _recordPeer(id, name, message);
          await _mesh?.addPeer(id);
          notifyListeners();
        }
      case Protocol.peerMuted:
        final id = message['peerId'];
        final peerMuted = message['muted'];
        if (id is String && peerMuted is bool && _names.containsKey(id)) {
          if (peerMuted) {
            _mutedPeers.add(id);
          } else {
            _mutedPeers.remove(id);
          }
          notifyListeners();
        }
      case Protocol.speakPermission:
        final id = message['peerId'];
        final allowed = message['canSpeak'];
        if (id is! String || allowed is! bool) {
          return;
        }
        if (id == selfId) {
          await _setSelfCanSpeak(allowed);
        } else if (_names.containsKey(id)) {
          _setPeerCanSpeak(id, allowed);
        }
        notifyListeners();
      case Protocol.peerLeft:
        final id = message['peerId'];
        if (id is String) {
          _names.remove(id);
          _mutedPeers.remove(id);
          _revokedPeers.remove(id);
          await _mesh?.removePeer(id);
          notifyListeners();
        }
      case Protocol.signal:
        final from = message['from'];
        final payload = message['payload'];
        if (from is String && payload is Map) {
          await _mesh?.handleSignal(from, Map<String, dynamic>.from(payload));
        }
    }
  }

  void _recordPeer(String id, String name, Map<dynamic, dynamic> state) {
    _names[id] = name;
    if (state['muted'] == true) {
      _mutedPeers.add(id);
    } else {
      _mutedPeers.remove(id);
    }
    _setPeerCanSpeak(id, state['canSpeak'] != false);
  }

  /// Restoring permission leaves the peer muted until they unmute themselves.
  void _setPeerCanSpeak(String id, bool allowed) {
    if (allowed) {
      _revokedPeers.remove(id);
    } else {
      _revokedPeers.add(id);
      _mutedPeers.add(id);
    }
    _mesh?.setPeerSilenced(id, !allowed);
  }

  Future<void> _setSelfCanSpeak(bool allowed) async {
    canSpeak = allowed;
    if (!allowed) {
      await setMuted(true);
    }
  }

  /// The room-wide setting. Only meaningful on the host.
  bool get everyoneCanSpeak => _server?.roster.everyoneCanSpeak ?? true;

  void setPeerCanSpeak(String peerId, bool allowed) {
    _server?.setCanSpeak(peerId, allowed);
  }

  void setEveryoneCanSpeak(bool allowed) {
    _server?.setEveryoneCanSpeak(allowed);
    notifyListeners();
  }

  Future<void> setMuted(bool value) async {
    if (!value && !canSpeak) {
      return;
    }
    muted = value;
    await _mesh?.setMuted(value);
    _client?.send({'type': Protocol.mute, 'muted': value});
    notifyListeners();
  }

  AudioOutput get audioOutput => _mesh?.audioOutput ?? _audioOutput;

  AudioOutput? get connectedHeadset =>
      _mesh?.connectedHeadset ?? _connectedHeadset;

  bool get speakerOn => audioOutput == AudioOutput.speaker;

  @visibleForTesting
  void setConnectedHeadsetForTesting(AudioOutput? headset) {
    _connectedHeadset = headset;
    _audioOutput = headset ?? AudioOutput.speaker;
    notifyListeners();
  }

  Future<void> toggleAudioOutput() async {
    if (_mesh != null) {
      await _mesh!.toggleAudioOutput();
    } else if (_connectedHeadset != null) {
      _audioOutput = _audioOutput == AudioOutput.speaker
          ? _connectedHeadset!
          : AudioOutput.speaker;
    } else {
      _audioOutput = _audioOutput == AudioOutput.speaker
          ? AudioOutput.earpiece
          : AudioOutput.speaker;
    }
    notifyListeners();
  }

  Future<void> setSpeaker(bool value) async {
    _audioOutput = value ? AudioOutput.speaker : AudioOutput.earpiece;
    await _mesh?.setSpeakerphone(value);
    notifyListeners();
  }

  Future<String?> startHotspot() async {
    if (!Platform.isAndroid) {
      return 'Hotspot hosting is available on the Android phone.';
    }
    try {
      await AppPermissions.ensureHotspot();
      hotspot = await HotspotControl.start();
      hotspotRunning = true;
      addresses = await LanCandidates.localPrivateIpv4();
      error = null;
      notifyListeners();
      return null;
    } catch (caught) {
      return _message(caught);
    }
  }

  Future<void> openHotspotSettings() => HotspotControl.openSettings();

  Future<void> leave() async {
    _left = true;
    await _shutdown();
    code = null;
    isHost = false;
    addresses = const [];
    hotspot = null;
    hotspotRunning = false;
    _audioOutput = AudioOutput.speaker;
    _connectedHeadset = null;
    notice = null;
    notifyListeners();
  }

  Future<void> _shutdown() async {
    final mesh = _mesh;
    _mesh = null;
    await mesh?.close();
    final client = _client;
    _client = null;
    client?.send({'type': Protocol.leave});
    await client?.close();
    final broadcast = _broadcast;
    _broadcast = null;
    await broadcast?.stop();
    final server = _server;
    _server = null;
    await server?.close();
    if (hotspotRunning) {
      await HotspotControl.stop();
    }
    await CallService.stop();
    _names.clear();
    _mutedPeers.clear();
    _revokedPeers.clear();
    muted = true;
    canSpeak = true;
    port = null;
  }

  String _reason(Object? reason) {
    return switch (reason) {
      Protocol.badCode => 'That room code is wrong.',
      _ => 'The room refused the connection.',
    };
  }

  String _message(Object caught) {
    if (caught is StateError) {
      return caught.message;
    }
    if (caught is TimeoutException) {
      return 'The room did not answer.';
    }
    return 'Could not open the room.';
  }
}
