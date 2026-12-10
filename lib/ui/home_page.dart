import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../src/call_session.dart';
import 'join_page.dart';
import 'room_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.session, required this.initialName});

  final CallSession session;
  final String initialName;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _saveName() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('display_name', _name.text.trim());
  }

  Future<void> _host() async {
    await _saveName();
    final opened = await widget.session.host(_name.text);
    if (!mounted || !opened) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => RoomPage(session: widget.session),
      ),
    );
  }

  Future<void> _join() async {
    await _saveName();
    if (!mounted) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) =>
            JoinPage(session: widget.session, name: _name.text),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Local Comm')),
      body: ListenableBuilder(
        listenable: widget.session,
        builder: (context, _) {
          final session = widget.session;
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                'A voice room for phones on the same Wi-Fi. Nothing leaves the local network.',
                style: theme.textTheme.bodyLarge,
              ),
              const SizedBox(height: 24),
              TextField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Your name',
                  border: OutlineInputBorder(),
                ),
              ),
              if (session.error != null) ...[
                const SizedBox(height: 16),
                Text(
                  session.error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ],
              const SizedBox(height: 24),
              FilledButton(
                onPressed: session.busy ? null : _host,
                child: const Text('Host a room'),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: session.busy ? null : _join,
                child: const Text('Join a room'),
              ),
            ],
          );
        },
      ),
    );
  }
}
