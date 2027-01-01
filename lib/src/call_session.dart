import 'dart:async';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_webrtc/flutter_webrtc.dart'
    show AndroidAudioConfiguration, Helper;

import 'call_service.dart';
import 'discovery.dart';
import 'hotspot.dart';
import 'lan_candidates.dart';
import 'mesh.dart';
import 'music.dart';
import 'permissions.dart';
import 'protocol.dart';
import 'roster.dart';
import 'self_signed_cert.dart';
import 'signaling_client.dart';
import 'signaling_server.dart';
import 'wifi_route.dart';

class PeerStatus {
  const PeerStatus({
    required this.id,
    required this.name,
    required this.link,
    required this.muted,
    required this.speaking,
    this.canSpeak = true,
    this.sharingMusic = false,
  });

  final String id;
  final String name;
  final String link;
  final bool muted;
  final bool speaking;
  final bool canSpeak;
  final bool sharingMusic;
}

class CallSession extends ChangeNotifier {
  CallSession() {
    music
      ..addListener(notifyListeners)
      ..onEnded = () => unawaited(stopMusic());
  }

  final String selfId = newPeerId();
  final MusicShare music = MusicShare();

  /// Who is sharing music with the room, which may be this phone.
  String? musicSharerId;
  Completer<bool>? _musicRequest;
  bool _startingMusic = false;

  /// The room code for this room, or null for an open room (and before
  /// hosting or joining one).
  String? code;

  /// The host's saved preference for the next room they host, persisted by
  /// the UI layer. While hosting, [code] says what is actually in effect.
  bool requireRoomCode = true;

  int? port;
  bool isHost = false;
  bool muted = true;

  /// False while the host has revoked this person's permission to speak.
  bool canSpeak = true;
  AudioOutput _audioOutput = AudioOutput.speaker;
  AudioOutput? _connectedHeadset;
  bool busy = false;
  bool roomClosed = false;
  String? error;
  String? notice;
  List<String> addresses = const [];
  HotspotCredentials? hotspot;
  bool hotspotRunning = false;

  final Map<String, String> _names = {};
  final Set<String> _mutedPeers = {};
  final Set<String> _revokedPeers = {};
  SignalingServer? _server;

  /// Temp directory holding the HTTPS cert/key while hosting.
  Directory? _certDir;
  SignalingClient? _client;
  BonsoirBroadcast? _broadcast;

  /// The host's advertised room name, kept so the broadcast can be restarted
  /// with fresh attributes when the room code setting changes.
  String? _advertisedName;
  bool _changingRequireCode = false;

  /// Whether the server told us the room code in its joined message, so
  /// [_enter] does not overwrite it with the code we merely tried.
  bool _serverSentCode = false;
  VoiceMesh? _mesh;
  bool _left = false;
  WifiRouteResult? _wifiRoute;

  List<PeerStatus> get peers => [
    for (final entry in _names.entries)
      PeerStatus(
        id: entry.key,
        name: entry.value,
        link: _mesh?.linkLabel(entry.key) ?? 'Connecting',
        muted: _mutedPeers.contains(entry.key),
        canSpeak: !_revokedPeers.contains(entry.key),
        sharingMusic: entry.key == musicSharerId,
        // Music would otherwise look like constant speech.
        speaking:
            entry.key != musicSharerId &&
            !_mutedPeers.contains(entry.key) &&
            (_mesh?.isSpeaking(entry.key) ?? false),
      ),
  ];

  int get people => _names.length + (_client == null ? 0 : 1);

  bool get canStartHotspot => Platform.isAndroid;

  Future<bool> hasLocalNetwork() async {
    if (hotspotRunning) {
      return true;
    }
    if (Platform.isAndroid) {
      try {
        return await HotspotControl.hasWifiOrHotspot();
      } catch (_) {
        // Fall through to interface check if the platform channel is unavailable.
      }
    }
    return (await LanCandidates.localPrivateIpv4()).isNotEmpty;
  }

  Future<bool> host(
    String rawName, {
    bool requireCode = true,
    bool withHotspot = false,
  }) {
    return _enter(
      rawName,
      asHost: true,
      requireCode: requireCode,
      withHotspot: withHotspot,
    );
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
    bool requireCode = true,
    bool withHotspot = false,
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
    // An empty code means "try without one" for an open room; the host
    // still enforces a code if the room has one.
    if (!asHost && code != null && code.isNotEmpty && !isRoomCode(code)) {
      error = 'The room code is 4 digits.';
      notifyListeners();
      return false;
    }
    busy = true;
    roomClosed = false;
    error = null;
    notice = null;
    _left = false;
    _serverSentCode = false;
    _wifiRoute = null;
    notifyListeners();
    try {
      if (!await AppPermissions.ensureCall()) {
        error = 'Microphone permission is required.';
        return false;
      }
      if (!await CallService.start()) {
        notice = 'The call may stop when the screen locks.';
      }
      final String? roomCode;
      final String hostAddress;
      final int hostPort;
      if (asHost) {
        if (withHotspot) {
          final failure = await startHotspot();
          if (failure != null) {
            error = failure;
            return false;
          }
        }
        requireRoomCode = requireCode;
        roomCode = requireCode ? newRoomCode() : null;
        final webPage = await _loadWebPage();
        final server = await SignalingServer.start(
          code: roomCode,
          hostId: selfId,
          webPage: webPage,
          // Browsers only expose the microphone on secure origins, so the
          // speaking page is served over HTTPS with a locally made cert.
          secureContext: webPage == null ? null : await _webSecureContext(),
        );
        _server = server;
        hostAddress = '127.0.0.1';
        hostPort = server.port;
        addresses = await LanCandidates.localPrivateIpv4();
        _advertisedName = name;
        try {
          _broadcast = await advertiseRoom(
            name: name,
            port: hostPort,
            requiresCode: roomCode != null,
          );
        } catch (_) {
          notice = 'Nearby phones may not see this room. Tap the cog to find the address to share.';
        }
        isHost = true;
      } else {
        roomCode = code == null || code.isEmpty ? null : code;
        hostAddress = host!;
        hostPort = port!;
        isHost = false;
        _wifiRoute = await WifiRoute.use(hostAddress);
      }
      this.port = hostPort;
      await _connect(
        name: name,
        host: hostAddress,
        port: hostPort,
        code: roomCode ?? '',
      );
      // Prefer the server's word (null for an open room we joined with a
      // stray code); older hosts do not send one, so keep what we tried.
      if (!_serverSentCode) {
        this.code = roomCode;
      }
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

  /// Port browsers use to join over HTTPS and speak, while hosting.
  int? get securePort => _server?.securePort;

  /// Makes (once per room) the self-signed cert for this phone's addresses
  /// and loads it for the HTTPS listener. Null when no address is known yet,
  /// which leaves speaking-in-a-browser unavailable for this room.
  Future<SecurityContext?> _webSecureContext() async {
    try {
      final local = await LanCandidates.localPrivateIpv4();
      if (local.isEmpty) return null;
      final cert = generateSelfSignedCert(ipAddresses: local);
      final dir = await Directory.systemTemp.createTemp('bridle_web');
      _certDir = dir;
      final certFile = File('${dir.path}/cert.pem')
        ..writeAsStringSync(cert.certificatePem);
      final keyFile = File('${dir.path}/key.pem')
        ..writeAsStringSync(cert.keyPem);
      return SecurityContext()
        ..useCertificateChain(certFile.path)
        ..usePrivateKey(keyFile.path);
    } catch (caught) {
      debugPrint('Web HTTPS unavailable: $caught');
      return null;
    }
  }

  /// The page for browser listeners. The room still works without it.
  Future<String?> _loadWebPage() async {
    try {
      return await rootBundle.loadString('assets/web/index.html');
    } catch (caught) {
      debugPrint('Web page unavailable: $caught');
      return null;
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
      setMixerMicMuted: music.setMicMuted,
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
        unawaited(_handleRemoteClose());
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
        if (message.containsKey('code')) {
          _serverSentCode = true;
          final roomCode = message['code'];
          code = roomCode is String ? roomCode : null;
        }
        if (message['canSpeak'] == false) {
          await _setSelfCanSpeak(false);
        }
        final sharer = message['musicSharer'];
        musicSharerId = sharer is String ? sharer : null;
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
      case Protocol.roomCode:
        // The host turned the room code on or off; follow suit so the
        // header keeps showing what joining now takes.
        final roomCode = message['code'];
        code = roomCode is String ? roomCode : null;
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
      case Protocol.musicSharer:
        final id = message['peerId'];
        musicSharerId = id is String ? id : null;
        if (musicSharerId == selfId) {
          _answerMusicRequest(true);
          if (!_startingMusic && !music.active) {
            // Permission arrived after this phone gave up waiting for it.
            await stopMusic();
          }
        } else if (music.active) {
          await stopMusic();
        }
        notifyListeners();
      case Protocol.musicDenied:
        _answerMusicRequest(false);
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
      await stopMusic();
      await setMuted(true);
    }
  }

  bool get sharingMusic => music.active;

  bool get canShareMusic => Platform.isAndroid;

  String? get musicSharerName => _names[musicSharerId];

  /// Shares [app], or whatever any other app plays when it is null.
  /// Returns a message to show if sharing did not start.
  Future<String?> shareApp(MusicApp? app) =>
      _shareMusic(() => music.startApp(app));

  Future<String?> shareFiles(List<MusicFile> files) =>
      _shareMusic(() => music.startFiles(files));

  Future<String?> _shareMusic(Future<bool> Function() begin) async {
    final mesh = _mesh;
    if (mesh == null || _startingMusic || music.active) {
      return null;
    }
    if (!canSpeak) {
      return 'The host has muted you.';
    }
    _startingMusic = true;
    String? failure;
    var started = false;
    try {
      if (!await _requestMusic()) {
        return 'Someone else is already sharing music.';
      }
      // Keep the call from pausing the music app when the output changes.
      await _setManageAudioFocus(false);
      await mesh.setSharingMusic(true);
      started = await begin();
    } on TimeoutException {
      failure = 'The host phone needs the updated app to share music.';
    } on StateError catch (caught) {
      failure = caught.message;
    } catch (caught) {
      debugPrint('Music sharing failed: $caught');
      failure = 'Could not share that audio.';
    } finally {
      _startingMusic = false;
    }
    // The host may have ended it while the system prompt was open.
    if (!started || musicSharerId != selfId || _mesh != mesh) {
      await stopMusic();
    }
    return failure;
  }

  Future<bool> _requestMusic() async {
    final request = Completer<bool>();
    _musicRequest = request;
    _client?.send({'type': Protocol.shareMusic, 'sharing': true});
    try {
      return await request.future.timeout(const Duration(seconds: 4));
    } finally {
      _musicRequest = null;
    }
  }

  void _answerMusicRequest(bool granted) {
    final request = _musicRequest;
    if (request != null && !request.isCompleted) {
      request.complete(granted);
    }
  }

  Future<void> stopMusic() async {
    if (!music.active && !_startingMusic && musicSharerId != selfId) {
      return;
    }
    if (musicSharerId == selfId) {
      musicSharerId = null;
    }
    _client?.send({'type': Protocol.shareMusic, 'sharing': false});
    // Turn a muted track off before the mixer lets the microphone through.
    await _mesh?.setSharingMusic(false);
    await music.stop();
    await _setManageAudioFocus(true);
    notifyListeners();
  }

  Future<void> _setManageAudioFocus(bool manage) async {
    if (Platform.isAndroid) {
      await Helper.setAndroidAudioConfiguration(
        AndroidAudioConfiguration(manageAudioFocus: manage),
      );
    }
  }

  @override
  void dispose() {
    music
      ..removeListener(notifyListeners)
      ..onEnded = null
      ..dispose();
    super.dispose();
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

  /// Whether joining this room needs a code. For the host this is the live
  /// setting; for a guest it is whether they joined with one.
  bool get requiresCode => code != null;

  /// Turns the room code on or off for a hosted room, without restarting it.
  /// Turning it off lets anyone on the network join; turning it back on
  /// mints a new code. The broadcast is restarted so nearby phones see the
  /// change, and the setting becomes the remembered preference.
  Future<void> setRequireCode(bool required) async {
    final server = _server;
    if (!isHost ||
        server == null ||
        _changingRequireCode ||
        requiresCode == required) {
      return;
    }
    _changingRequireCode = true;
    try {
      requireRoomCode = required;
      code = server.setRequireCode(required);
      notifyListeners();
      final name = _advertisedName;
      final roomPort = port;
      final broadcast = _broadcast;
      _broadcast = null;
      await broadcast?.stop();
      if (name == null || roomPort == null || _server == null) {
        return;
      }
      try {
        final restarted = await advertiseRoom(
          name: name,
          port: roomPort,
          requiresCode: required,
        );
        if (_server == null) {
          // The room closed while the broadcast was restarting.
          await restarted.stop();
        } else {
          _broadcast = restarted;
        }
      } catch (_) {
        // The server already enforces the new setting; nearby phones may
        // keep showing the old one until the room restarts.
        notice = 'Nearby phones may not see the new room setting. Tap the cog to find the address to share.';
        notifyListeners();
      }
    } finally {
      _changingRequireCode = false;
    }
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
    roomClosed = false;
    await _shutdown();
    _resetRoomState();
    notifyListeners();
  }

  Future<void> _handleRemoteClose() async {
    if (_left) {
      return;
    }
    _left = true;
    roomClosed = true;
    error = 'The room connection closed.';
    notifyListeners();
    await _shutdown(sendLeave: false);
    _resetRoomState();
    notifyListeners();
  }

  void _resetRoomState() {
    code = null;
    isHost = false;
    addresses = const [];
    hotspot = null;
    hotspotRunning = false;
    _audioOutput = AudioOutput.speaker;
    _connectedHeadset = null;
    notice = null;
  }

  Future<void> _shutdown({bool sendLeave = true}) async {
    _answerMusicRequest(false);
    await stopMusic();
    musicSharerId = null;
    final mesh = _mesh;
    _mesh = null;
    await mesh?.close();
    final client = _client;
    _client = null;
    if (sendLeave) {
      client?.send({'type': Protocol.leave});
    }
    await client?.close();
    final broadcast = _broadcast;
    _broadcast = null;
    _advertisedName = null;
    await broadcast?.stop();
    final server = _server;
    _server = null;
    await server?.close();
    final certDir = _certDir;
    _certDir = null;
    try {
      await certDir?.delete(recursive: true);
    } catch (_) {
      // Leftover temp files are harmless; the OS clears them eventually.
    }
    if (hotspotRunning) {
      await HotspotControl.stop();
      hotspot = null;
      hotspotRunning = false;
    }
    await WifiRoute.release();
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
    final unreachable = caught is TimeoutException || caught is SocketException;
    if (unreachable && _wifiRoute == WifiRouteResult.refused) {
      return 'Could not reach the host. A VPN may be blocking Bridle. Turn it off, or exclude Bridle in the VPN app, then try again.';
    }
    if (unreachable && _wifiRoute != null) {
      return "Could not reach the host. Check that this phone is still on the host's Wi-Fi or hotspot.";
    }
    if (caught is TimeoutException) {
      return 'The room did not answer.';
    }
    return 'Could not open the room.';
  }
}
