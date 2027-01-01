import 'dart:convert';
import 'dart:io';

import 'lan_candidates.dart';
import 'protocol.dart';
import 'roster.dart';

class SignalingServer {
  SignalingServer._({
    required this.code,
    required this._http,
    this._https,
    required this._webPage,
    String? hostId,
  }) : roster = RoomRoster(hostId: hostId);

  /// The room code, or null while the room is open to anyone on the network.
  /// Changed only by the app that owns this server, like speaking permissions.
  String? code;
  final HttpServer _http;

  /// The HTTPS twin of [_http] for browsers that want to speak, or null when
  /// no secure listener was set up. Shares the roster and page handler.
  final HttpServer? _https;

  /// HTML for people listening in a browser, or null to serve no page.
  final String? _webPage;
  final RoomRoster roster;
  final Map<String, WebSocket> _sockets = {};

  /// Where each socket connected from, as seen by this phone.
  final Expando<String> _remoteAddresses = Expando();

  int get port => _http.port;

  /// Port of the HTTPS listener, or null when browsers cannot speak here.
  int? get securePort => _https?.port;

  static Future<SignalingServer> start({
    required String? code,
    String? hostId,
    String? webPage,
    SecurityContext? secureContext,
  }) async {
    final http = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    final https = secureContext == null
        ? null
        : await HttpServer.bindSecure(
            InternetAddress.anyIPv4,
            0,
            secureContext,
          );
    final server = SignalingServer._(
      code: code,
      http: http,
      https: https,
      webPage: webPage,
      hostId: hostId,
    );
    http.listen(server._onRequest);
    https?.listen(server._onRequest);
    return server;
  }

  /// Speaking permissions are changed only by the app that owns this server.
  /// They are deliberately not reachable through a socket message.
  void setCanSpeak(String peerId, bool allowed) {
    final sharer = roster.musicSharer;
    if (roster.setCanSpeak(peerId, allowed)) {
      _announcePermission(peerId, allowed);
    }
    _announceMusicIfChanged(sharer);
  }

  /// Turns the room code on (minting a new one if the room was open) or off.
  /// Everyone in the room is told, so their headers can follow suit.
  /// Returns the code in effect afterwards, or null for an open room.
  String? setRequireCode(bool required) {
    final next = required ? (code ?? newRoomCode()) : null;
    if (next == code) {
      return code;
    }
    code = next;
    _broadcast(message: {'type': Protocol.roomCode, 'code': code});
    return code;
  }

  bool get requiresCode => code != null;

  void setEveryoneCanSpeak(bool allowed) {
    final sharer = roster.musicSharer;
    for (final peerId in roster.setEveryoneCanSpeak(allowed)) {
      _announcePermission(peerId, allowed);
    }
    _announceMusicIfChanged(sharer);
  }

  void _announceMusicIfChanged(String? previous) {
    if (roster.musicSharer != previous) {
      _broadcast(
        message: {'type': Protocol.musicSharer, 'peerId': roster.musicSharer},
      );
    }
  }

  void _announcePermission(String peerId, bool allowed) {
    _broadcast(
      message: {
        'type': Protocol.speakPermission,
        'peerId': peerId,
        'canSpeak': allowed,
      },
    );
  }

  Future<void> close() async {
    for (final socket in _sockets.values) {
      await socket.close();
    }
    _sockets.clear();
    await _http.close(force: true);
    await _https?.close(force: true);
  }

  Future<void> _onRequest(HttpRequest request) async {
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      await _servePage(request);
      return;
    }
    // Only available before the upgrade takes over the connection.
    final remoteAddress = request.connectionInfo?.remoteAddress.address;
    final socket = await WebSocketTransformer.upgrade(request);
    _remoteAddresses[socket] = remoteAddress;
    String? peerId;
    socket.listen(
      (data) {
        if (data is! String) {
          return;
        }
        final decoded = jsonDecode(data);
        if (decoded is! Map) {
          return;
        }
        peerId = _onMessage(
          socket: socket,
          peerId: peerId,
          message: Map<String, dynamic>.from(decoded),
        );
      },
      onDone: () => _drop(peerId, socket),
      onError: (_) => _drop(peerId, socket),
    );
  }

  Future<void> _servePage(HttpRequest request) async {
    final response = request.response;
    final page = _webPage;
    if (page == null) {
      response.statusCode = HttpStatus.upgradeRequired;
    } else if (request.method != 'GET' || request.uri.path != '/') {
      response.statusCode = HttpStatus.notFound;
    } else {
      response.headers
        ..contentType = ContentType.html
        ..set(HttpHeaders.cacheControlHeader, 'no-store');
      response.write(page);
    }
    await response.close();
  }

  String? _onMessage({
    required WebSocket socket,
    required String? peerId,
    required Map<String, dynamic> message,
  }) {
    switch (message['type']) {
      case Protocol.join:
        return _join(socket, message);
      case Protocol.signal:
        _relay(peerId, message);
        return peerId;
      case Protocol.mute:
        _mute(peerId, message);
        return peerId;
      case Protocol.shareMusic:
        _shareMusic(socket, peerId, message);
        return peerId;
      case Protocol.leave:
        _drop(peerId, socket);
        socket.close();
        return null;
      default:
        return peerId;
    }
  }

  String? _join(WebSocket socket, Map<String, dynamic> message) {
    final peerId = message['peerId'];
    final name = message['name'];
    final rawCode = message['code'];
    // An open room is joined with no code at all; a coded room still needs
    // the right one, which the roster check below enforces.
    if (peerId is! String ||
        name is! String ||
        (rawCode != null && rawCode is! String)) {
      _send(socket, {'type': Protocol.error, 'reason': Protocol.badName});
      socket.close();
      return null;
    }
    final code = rawCode is String ? rawCode : '';
    // Browsers send a stable client id so refreshing cannot dodge a mute.
    final rawClientId = message['clientId'];
    final outcome = roster.join(
      peerId: peerId,
      name: name,
      code: code,
      expectedCode: this.code,
      clientId: rawClientId is String ? rawClientId : null,
    );
    if (!outcome.joined) {
      _send(socket, {
        'type': Protocol.error,
        'reason': switch (outcome.failure) {
          JoinFailure.badCode => Protocol.badCode,
          JoinFailure.badName || null => Protocol.badName,
        },
      });
      socket.close();
      return null;
    }
    final previous = _sockets[peerId];
    _sockets[peerId] = socket;
    previous?.close();
    final canSpeak = roster.canSpeak(peerId);
    _send(socket, {
      'type': Protocol.joined,
      'peerId': peerId,
      'canSpeak': canSpeak,
      // Null for an open room, so the joiner starts out in sync.
      'code': this.code,
      'musicSharer': roster.musicSharer,
      'peers': [for (final peer in outcome.peersBefore) peer.toJson()],
    });
    _broadcast(
      except: peerId,
      message: {
        'type': Protocol.peerJoined,
        'peerId': peerId,
        'name': normalizeName(name),
        'muted': true,
        'canSpeak': canSpeak,
      },
    );
    return peerId;
  }

  void _mute(String? peerId, Map<String, dynamic> message) {
    if (peerId == null || !_sockets.containsKey(peerId)) {
      return;
    }
    final muted = message['muted'];
    if (muted is! bool) {
      return;
    }
    if (!roster.setMuted(peerId, muted)) {
      return;
    }
    _broadcast(
      except: peerId,
      message: {'type': Protocol.peerMuted, 'peerId': peerId, 'muted': muted},
    );
  }

  void _shareMusic(
    WebSocket socket,
    String? peerId,
    Map<String, dynamic> message,
  ) {
    if (peerId == null || _sockets[peerId] != socket) {
      return;
    }
    final previous = roster.musicSharer;
    if (message['sharing'] != true) {
      roster.stopMusic(peerId);
    } else if (!roster.startMusic(peerId)) {
      _send(socket, {'type': Protocol.musicDenied});
      return;
    }
    _announceMusicIfChanged(previous);
  }

  void _relay(String? from, Map<String, dynamic> message) {
    if (from == null || !_sockets.containsKey(from)) {
      return;
    }
    final to = message['to'];
    final payload = message['payload'];
    if (to is! String || payload is! Map) {
      return;
    }
    final dest = _sockets[to];
    if (dest == null) {
      return;
    }
    final resolved = _resolveMdns(
      Map<String, dynamic>.from(payload),
      _remoteAddresses[_sockets[from]!],
    );
    if (resolved == null) {
      return;
    }
    _send(dest, {'type': Protocol.signal, 'from': from, 'payload': resolved});
  }

  /// Browsers hide their address behind an mDNS name and cannot look it up
  /// themselves, so the address they connected from is filled in here. The app
  /// does this before sending, so its messages pass through unchanged.
  /// Returns null when the message holds no usable candidate.
  static Map<String, dynamic>? _resolveMdns(
    Map<String, dynamic> payload,
    String? address,
  ) {
    if (address == null) {
      return payload;
    }
    final candidate = payload['candidate'];
    if (candidate is String && candidate.contains('.local')) {
      final lines = LanCandidates.rewriteCandidate(candidate, [address]);
      return lines.isEmpty ? null : {...payload, 'candidate': lines.first};
    }
    final sdp = payload['sdp'];
    if (sdp is String && sdp.contains('.local')) {
      return {
        ...payload,
        'sdp': LanCandidates.rewriteSdp(sdp, [address]),
      };
    }
    return payload;
  }

  void _drop(String? peerId, WebSocket socket) {
    if (peerId == null || _sockets[peerId] != socket) {
      return;
    }
    _sockets.remove(peerId);
    final sharer = roster.musicSharer;
    if (roster.leave(peerId) == null) {
      return;
    }
    _announceMusicIfChanged(sharer);
    _broadcast(message: {'type': Protocol.peerLeft, 'peerId': peerId});
  }

  void _broadcast({required Map<String, dynamic> message, String? except}) {
    for (final entry in _sockets.entries) {
      if (entry.key == except) {
        continue;
      }
      _send(entry.value, message);
    }
  }

  void _send(WebSocket socket, Map<String, dynamic> message) {
    socket.add(jsonEncode(message));
  }
}
