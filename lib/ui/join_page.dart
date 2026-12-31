import 'package:material_ui/material_ui.dart';

import '../src/call_session.dart';
import '../src/discovery.dart';
import 'room_page.dart';

class JoinPage extends StatefulWidget {
  const JoinPage({super.key, required this.session, required this.name});

  final CallSession session;
  final String name;

  @override
  State<JoinPage> createState() => _JoinPageState();
}

class _JoinPageState extends State<JoinPage> {
  final RoomBrowser _browser = RoomBrowser();
  final TextEditingController _host = TextEditingController();
  final TextEditingController _port = TextEditingController();
  final TextEditingController _code = TextEditingController();
  String? _error;
  bool _joining = false;

  @override
  void initState() {
    super.initState();
    _browser.addListener(_refresh);
    _startBrowser();
  }

  Future<void> _startBrowser() async {
    try {
      await _browser.start();
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not look for rooms. Enter the host address instead.';
        });
      }
    }
  }

  void _refresh() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _browser.removeListener(_refresh);
    _browser.stop();
    _host.dispose();
    _port.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<bool> _join({
    required String host,
    required int port,
    String? code,
  }) async {
    final roomCode = code ?? _code.text.trim();
    setState(() {
      _joining = true;
      _error = null;
    });
    final opened = await widget.session.join(
      rawName: widget.name,
      host: host,
      port: port,
      code: roomCode,
    );
    if (!mounted) {
      // The person backed out while the room was still answering.
      if (opened) {
        await widget.session.leave();
      }
      return opened;
    }
    if (!opened) {
      setState(() {
        _joining = false;
        _error = widget.session.error;
      });
      return false;
    }
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (context) => RoomPage(session: widget.session),
      ),
    );
    return true;
  }

  Future<void> _joinDiscovered(DiscoveredRoom room) async {
    if (!room.requiresCode) {
      final opened = await _join(host: room.host, port: room.port, code: '');
      if (opened || !mounted) {
        return;
      }
      // The host may have turned the code on between advertising the room
      // and this tap. Ask for it now rather than just failing.
      if (widget.session.error != 'That room code is wrong.') {
        return;
      }
      setState(() => _error = null);
    }
    if (!mounted) {
      return;
    }
    final code = await showDialog<String>(
      context: context,
      builder: (context) => _CodeDialog(roomName: room.name),
    );
    if (code == null || !mounted) {
      return;
    }
    await _join(host: room.host, port: room.port, code: code);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rooms = _browser.rooms;
    final busy = _joining || widget.session.busy;
    return Scaffold(
      appBar: AppBar(title: const Text('Join a room')),
      // Kept outside the list so it stays visible however far that is scrolled.
      bottomNavigationBar: _joining || _error != null
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
                child: _joining
                    ? const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          LinearProgressIndicator(),
                          SizedBox(height: 8),
                          Text('Joining…'),
                        ],
                      )
                    : Text(
                        _error!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
              ),
            )
          : null,
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text('Rooms nearby', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          if (rooms.isEmpty)
            const Text('Looking for a host on this Wi-Fi…')
          else
            for (final room in rooms)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(room.name),
                subtitle: Text('${room.host}:${room.port}'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      room.requiresCode ? Icons.lock : Icons.lock_open,
                      size: 18,
                      color: theme.colorScheme.onSurfaceVariant,
                      semanticLabel: room.requiresCode
                          ? 'Room code required'
                          : 'Open room',
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                onTap: busy ? null : () => _joinDiscovered(room),
              ),
          const SizedBox(height: 24),
          Text('Or enter the host address', style: theme.textTheme.titleMedium),
          const SizedBox(height: 12),
          TextField(
            controller: _host,
            keyboardType: TextInputType.text,
            decoration: const InputDecoration(
              labelText: 'Host address',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _port,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Port',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _code,
            keyboardType: TextInputType.number,
            maxLength: 4,
            decoration: const InputDecoration(
              labelText: 'Room code (if required)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: busy
                ? null
                : () {
                    final port = int.tryParse(_port.text.trim());
                    if (port == null || _host.text.trim().isEmpty) {
                      setState(() {
                        _error = 'Enter the host address and port.';
                      });
                      return;
                    }
                    _join(host: _host.text.trim(), port: port);
                  },
            child: const Text('Join'),
          ),
        ],
      ),
    );
  }
}

class _CodeDialog extends StatefulWidget {
  const _CodeDialog({required this.roomName});

  final String roomName;

  @override
  State<_CodeDialog> createState() => _CodeDialogState();
}

class _CodeDialogState extends State<_CodeDialog> {
  final TextEditingController _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.roomName),
      content: TextField(
        controller: _code,
        autofocus: true,
        keyboardType: TextInputType.number,
        maxLength: 4,
        decoration: const InputDecoration(
          labelText: 'Room code',
          border: OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _code.text.trim()),
          child: const Text('Join'),
        ),
      ],
    );
  }
}
