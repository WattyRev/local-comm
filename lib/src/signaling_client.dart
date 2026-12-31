import 'dart:convert';
import 'dart:io';

class SignalingClient {
  SignalingClient(this._socket) {
    _socket.listen(
      (data) {
        if (data is! String || _closed) {
          return;
        }
        final decoded = jsonDecode(data);
        if (decoded is Map) {
          _deliver(Map<String, dynamic>.from(decoded));
        }
      },
      onDone: () {
        if (!_closed) {
          _onDone?.call();
        }
      },
      onError: (Object _) {
        if (!_closed) {
          _onDone?.call();
        }
      },
    );
  }

  final WebSocket _socket;
  final List<Map<String, dynamic>> _pending = [];
  bool _closed = false;
  void Function(Map<String, dynamic> message)? _onMessage;
  void Function()? _onDone;

  static Future<SignalingClient> connect({
    required String host,
    required int port,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final http = HttpClient();
    try {
      final socket = await WebSocket.connect(
        'ws://$host:$port',
        customClient: http,
      ).timeout(timeout);
      return SignalingClient(socket);
    } catch (_) {
      // Also abandons an attempt that is still waiting for an answer.
      http.close(force: true);
      rethrow;
    }
  }

  void listen({
    required void Function(Map<String, dynamic> message) onMessage,
    required void Function() onDone,
  }) {
    _onMessage = onMessage;
    _onDone = onDone;
    final queued = List<Map<String, dynamic>>.of(_pending);
    _pending.clear();
    for (final message in queued) {
      onMessage(message);
    }
  }

  void _deliver(Map<String, dynamic> message) {
    final listener = _onMessage;
    if (listener == null) {
      _pending.add(message);
      return;
    }
    listener(message);
  }

  void send(Map<String, dynamic> message) {
    if (_closed) {
      return;
    }
    _socket.add(jsonEncode(message));
  }

  Future<void> close() async {
    _closed = true;
    await _socket.close();
  }
}
