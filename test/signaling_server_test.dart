import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_comm/src/protocol.dart';
import 'package:local_comm/src/roster.dart';
import 'package:local_comm/src/signaling_client.dart';
import 'package:local_comm/src/signaling_server.dart';

void main() {
  test('gives up on a host that never answers', () async {
    final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(silent.close);
    silent.listen((socket) => socket.listen((_) {}, onError: (_) {}));

    await expectLater(
      SignalingClient.connect(
        host: '127.0.0.1',
        port: silent.port,
        timeout: const Duration(milliseconds: 200),
      ),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('relays signals and enforces the room code', () async {
    final server = await SignalingServer.start(code: '1234');
    addTearDown(server.close);

    final clients = <_Client>[];
    for (var index = 0; index < 3; index++) {
      final client = await _Client.join(
        server.port,
        'peer-$index',
        'Person $index',
        '1234',
      );
      clients.add(client);
      expect((await client.next())['type'], Protocol.joined);
    }

    final notices = <Map<String, dynamic>>[];
    while (notices.length < 2) {
      notices.add(await clients.first.next());
    }
    expect(
      notices.where((message) => message['type'] == Protocol.peerJoined),
      hasLength(2),
    );

    clients[1].send({
      'type': Protocol.signal,
      'to': 'peer-0',
      'payload': {'kind': 'offer', 'sdp': 'v=0'},
    });
    final relayed = await clients.first.next();
    expect(relayed['from'], 'peer-1');
    expect(relayed['payload'], {'kind': 'offer', 'sdp': 'v=0'});

    final wrong = await _Client.join(server.port, 'nope', 'Nope', '9999');
    addTearDown(wrong.close);
    expect((await wrong.next())['reason'], Protocol.badCode);

    for (final client in clients) {
      await client.close();
    }
  });

  test('serves the web page beside the room socket', () async {
    const page = '<!doctype html><title>Écoute</title>';
    final server = await SignalingServer.start(code: '1234', webPage: page);
    addTearDown(server.close);

    final home = await _request(server.port, 'GET', '/');
    expect(home.status, HttpStatus.ok);
    expect(home.body, page);
    expect(home.contentType, 'text/html; charset=utf-8');
    expect(home.cacheControl, 'no-store');
    expect(
      (await _request(server.port, 'GET', '/favicon.ico')).status,
      HttpStatus.notFound,
    );
    expect(
      (await _request(server.port, 'POST', '/')).status,
      HttpStatus.notFound,
    );

    final client = await _Client.join(server.port, 'peer-0', 'Ada', '1234');
    addTearDown(client.close);
    expect((await client.next())['type'], Protocol.joined);
  });

  test('asks for an upgrade when there is no web page', () async {
    final server = await SignalingServer.start(code: null);
    addTearDown(server.close);
    expect(
      (await _request(server.port, 'GET', '/')).status,
      HttpStatus.upgradeRequired,
    );
  });

  test('fills in the address a browser hides behind an mDNS name', () async {
    final server = await SignalingServer.start(code: null);
    addTearDown(server.close);
    final app = await _Client.join(server.port, 'app', 'Ada', '');
    addTearDown(app.close);
    await app.next();
    final web = await _Client.join(server.port, 'web', 'Bob', '');
    addTearDown(web.close);
    await web.next();
    await app.next();

    Future<Object?> relay(Map<String, dynamic> payload) async {
      web.send({'type': Protocol.signal, 'to': 'app', 'payload': payload});
      return (await app.next())['payload'];
    }

    expect(
      await relay({
        'kind': 'candidate',
        'candidate': 'candidate:1 1 udp 1 ab-cd.local 50000 typ host',
        'sdpMid': '0',
        'sdpMLineIndex': 0,
      }),
      {
        'kind': 'candidate',
        'candidate': 'candidate:1 1 udp 1 127.0.0.1 50000 typ host',
        'sdpMid': '0',
        'sdpMLineIndex': 0,
      },
    );
    expect(
      await relay({
        'kind': 'answer',
        'sdp': 'v=0\r\na=candidate:1 1 udp 1 ab-cd.local 9 typ host\r\n',
      }),
      {
        'kind': 'answer',
        'sdp': 'v=0\r\na=candidate:1 1 udp 1 127.0.0.1 9 typ host\r\n',
      },
    );
    const plain = {
      'kind': 'candidate',
      'candidate': 'candidate:1 1 udp 1 192.168.1.8 50000 typ host',
    };
    expect(await relay(plain), plain);
  });

  test(
    'an open room lets anyone join until the host turns the code on',
    () async {
      final server = await SignalingServer.start(code: null);
      addTearDown(server.close);
      expect(server.requiresCode, isFalse);

      final clients = <_Client>[];
      Future<_Client> join(String id, String code) async {
        final client = await _Client.join(server.port, id, id, code);
        clients.add(client);
        return client;
      }

      expect(
        (await (await join('peer-0', '')).next())['type'],
        Protocol.joined,
      );
      expect(
        (await (await join('peer-1', '9999')).next())['type'],
        Protocol.joined,
      );

      final code = server.setRequireCode(true);
      expect(code, isNotNull);
      expect(server.code, code);
      expect(server.requiresCode, isTrue);
      expect(
        (await (await join('peer-2', '')).next())['reason'],
        Protocol.badCode,
      );
      expect(
        (await (await join('peer-3', code!)).next())['type'],
        Protocol.joined,
      );

      expect(server.setRequireCode(false), isNull);
      expect(
        (await (await join('peer-4', '')).next())['type'],
        Protocol.joined,
      );

      for (final client in clients) {
        await client.close();
      }
    },
  );

  test('announces room code changes to everyone in the room', () async {
    final server = await SignalingServer.start(code: '1234', hostId: 'host');
    addTearDown(server.close);

    final host = await _Client.join(server.port, 'host', 'Ada', '1234');
    addTearDown(host.close);
    final hostJoined = await host.next();
    expect(hostJoined['type'], Protocol.joined);
    expect(hostJoined['code'], '1234');

    final guest = await _Client.join(server.port, 'guest', 'Bob', '1234');
    addTearDown(guest.close);
    expect((await guest.next())['code'], '1234');
    expect((await host.next())['type'], Protocol.peerJoined);

    server.setRequireCode(false);
    for (final client in [host, guest]) {
      expect(await client.next(), {'type': Protocol.roomCode, 'code': null});
    }

    final walkIn = await _Client.join(server.port, 'walk-in', 'Cy', '');
    addTearDown(walkIn.close);
    final walkInJoined = await walkIn.next();
    expect(walkInJoined['type'], Protocol.joined);
    expect(walkInJoined.containsKey('code'), isTrue);
    expect(walkInJoined['code'], isNull);
    expect((await host.next())['type'], Protocol.peerJoined);
    expect((await guest.next())['type'], Protocol.peerJoined);

    final newCode = server.setRequireCode(true)!;
    expect(isRoomCode(newCode), isTrue);
    for (final client in [host, guest, walkIn]) {
      expect(await client.next(), {'type': Protocol.roomCode, 'code': newCode});
    }
  });

  test('broadcasts mute state and includes it for late joiners', () async {
    final server = await SignalingServer.start(code: '1234');
    addTearDown(server.close);

    final first = await _Client.join(server.port, 'peer-0', 'Ada', '1234');
    addTearDown(first.close);
    expect((await first.next())['type'], Protocol.joined);

    final second = await _Client.join(server.port, 'peer-1', 'Bob', '1234');
    addTearDown(second.close);
    expect((await second.next())['type'], Protocol.joined);
    final peerJoined = await first.next();
    expect(peerJoined['type'], Protocol.peerJoined);
    expect(peerJoined['muted'], isTrue);

    first.send({'type': Protocol.mute, 'muted': false});
    final unmutedNotice = await second.next();
    expect(unmutedNotice['type'], Protocol.peerMuted);
    expect(unmutedNotice['peerId'], 'peer-0');
    expect(unmutedNotice['muted'], isFalse);

    final third = await _Client.join(server.port, 'peer-2', 'Cy', '1234');
    addTearDown(third.close);
    final joined = await third.next();
    expect(joined['type'], Protocol.joined);
    final peers = (joined['peers'] as List).cast<Map<String, dynamic>>();
    final ada = peers.firstWhere((peer) => peer['peerId'] == 'peer-0');
    final bob = peers.firstWhere((peer) => peer['peerId'] == 'peer-1');
    expect(ada['muted'], isFalse);
    expect(bob['muted'], isTrue);
  });

  test('enforces and announces speaking permissions', () async {
    final server = await SignalingServer.start(code: '1234', hostId: 'host');
    addTearDown(server.close);

    final host = await _Client.join(server.port, 'host', 'Ada', '1234');
    addTearDown(host.close);
    expect((await host.next())['canSpeak'], isTrue);
    final guest = await _Client.join(server.port, 'guest', 'Bob', '1234');
    addTearDown(guest.close);
    expect((await guest.next())['canSpeak'], isTrue);
    expect((await host.next())['type'], Protocol.peerJoined);

    server.setCanSpeak('guest', false);
    for (final client in [host, guest]) {
      expect(await client.next(), {
        'type': Protocol.speakPermission,
        'peerId': 'guest',
        'canSpeak': false,
      });
    }

    // Neither an unmute nor a forged permission message gets through, so the
    // next thing the host hears is the mute that follows them.
    guest.send({'type': Protocol.mute, 'muted': false});
    guest.send({
      'type': Protocol.speakPermission,
      'peerId': 'guest',
      'canSpeak': true,
    });
    guest.send({'type': Protocol.mute, 'muted': true});
    final afterRejected = await host.next();
    expect(afterRejected['type'], Protocol.peerMuted);
    expect(afterRejected['muted'], isTrue);
    expect(server.roster.canSpeak('guest'), isFalse);

    server.setCanSpeak('guest', true);
    expect((await host.next())['canSpeak'], isTrue);
    expect((await guest.next())['canSpeak'], isTrue);
    guest.send({'type': Protocol.mute, 'muted': false});
    expect((await host.next())['muted'], isFalse);

    server.setEveryoneCanSpeak(false);
    final everyone = await host.next();
    expect(everyone['peerId'], 'guest');
    expect(everyone['canSpeak'], isFalse);

    final late = await _Client.join(server.port, 'late', 'Cy', '1234');
    addTearDown(late.close);
    final joined = await late.next();
    expect(joined['canSpeak'], isFalse);
    final peers = (joined['peers'] as List).cast<Map<String, dynamic>>();
    expect(
      peers.firstWhere((peer) => peer['peerId'] == 'guest')['canSpeak'],
      isFalse,
    );
    final notice = await host.next();
    expect(notice['type'], Protocol.peerJoined);
    expect(notice['muted'], isTrue);
    expect(notice['canSpeak'], isFalse);
  });

  test('announces who is sharing music, including to late joiners', () async {
    final server = await SignalingServer.start(code: '1234', hostId: 'host');
    addTearDown(server.close);
    final host = await _Client.join(server.port, 'host', 'Ada', '1234');
    addTearDown(host.close);
    expect((await host.next())['musicSharer'], isNull);
    final guest = await _Client.join(server.port, 'guest', 'Bob', '1234');
    addTearDown(guest.close);
    await guest.next();
    await host.next();

    Map<String, dynamic> sharer(String? id) => {
      'type': Protocol.musicSharer,
      'peerId': id,
    };

    guest.send({'type': Protocol.shareMusic, 'sharing': true});
    expect(await guest.next(), sharer('guest'));
    expect(await host.next(), sharer('guest'));

    host.send({'type': Protocol.shareMusic, 'sharing': true});
    expect((await host.next())['type'], Protocol.musicDenied);

    final late = await _Client.join(server.port, 'late', 'Cy', '1234');
    addTearDown(late.close);
    expect((await late.next())['musicSharer'], 'guest');
    await host.next();
    await guest.next();

    server.setCanSpeak('guest', false);
    expect((await host.next())['type'], Protocol.speakPermission);
    expect(await host.next(), sharer(null));

    late.send({'type': Protocol.shareMusic, 'sharing': true});
    expect(await host.next(), sharer('late'));
    await late.close();
    expect(await host.next(), sharer(null));
    expect((await host.next())['type'], Protocol.peerLeft);
  });
}

Future<({int status, String body, String? contentType, String? cacheControl})>
_request(int port, String method, String path) async {
  final http = HttpClient();
  try {
    final request = await http.open(method, '127.0.0.1', port, path);
    final response = await request.close();
    return (
      status: response.statusCode,
      body: await utf8.decodeStream(response),
      contentType: response.headers.value(HttpHeaders.contentTypeHeader),
      cacheControl: response.headers.value(HttpHeaders.cacheControlHeader),
    );
  } finally {
    http.close();
  }
}

class _Client {
  _Client(this.socket) {
    socket.listen((data) {
      _queue.add(Map<String, dynamic>.from(jsonDecode(data as String) as Map));
      final waiter = _waiter;
      if (waiter != null && !waiter.isCompleted) {
        waiter.complete();
      }
    });
  }

  final WebSocket socket;
  final List<Map<String, dynamic>> _queue = [];
  Completer<void>? _waiter;

  static Future<_Client> join(
    int port,
    String id,
    String name,
    String code,
  ) async {
    final socket = await WebSocket.connect('ws://127.0.0.1:$port');
    final client = _Client(socket);
    client.send({
      'type': Protocol.join,
      'peerId': id,
      'name': name,
      'code': code,
    });
    return client;
  }

  void send(Map<String, dynamic> message) {
    socket.add(jsonEncode(message));
  }

  Future<Map<String, dynamic>> next() async {
    while (_queue.isEmpty) {
      final waiter = Completer<void>();
      _waiter = waiter;
      if (_queue.isNotEmpty) {
        break;
      }
      await waiter.future.timeout(const Duration(seconds: 2));
    }
    return _queue.removeAt(0);
  }

  Future<void> close() => socket.close();
}
