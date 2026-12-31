import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_comm/src/protocol.dart';
import 'package:local_comm/src/signaling_server.dart';

void main() {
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

  test('broadcasts mute state and includes it for late joiners', () async {
    final server = await SignalingServer.start(code: '1234');
    addTearDown(server.close);

    final first = await _Client.join(server.port, 'peer-0', 'Ada', '1234');
    addTearDown(first.close);
    expect((await first.next())['type'], Protocol.joined);

    final second = await _Client.join(server.port, 'peer-1', 'Bob', '1234');
    addTearDown(second.close);
    expect((await second.next())['type'], Protocol.joined);
    expect((await first.next())['type'], Protocol.peerJoined);

    first.send({'type': Protocol.mute, 'muted': true});
    final mutedNotice = await second.next();
    expect(mutedNotice['type'], Protocol.peerMuted);
    expect(mutedNotice['peerId'], 'peer-0');
    expect(mutedNotice['muted'], isTrue);

    final third = await _Client.join(server.port, 'peer-2', 'Cy', '1234');
    addTearDown(third.close);
    final joined = await third.next();
    expect(joined['type'], Protocol.joined);
    final peers = (joined['peers'] as List).cast<Map<String, dynamic>>();
    final ada = peers.firstWhere((peer) => peer['peerId'] == 'peer-0');
    final bob = peers.firstWhere((peer) => peer['peerId'] == 'peer-1');
    expect(ada['muted'], isTrue);
    expect(bob['muted'], isFalse);
  });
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
