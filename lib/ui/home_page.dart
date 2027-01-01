import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../src/call_session.dart';
import '../src/discovery.dart';
import '../src/roster.dart';
import '../src/theme_controller.dart';
import 'app_drawer.dart';
import 'room_page.dart';

enum _HostChoice { cancel, hostAnyway, startWithHotspot }

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.session,
    required this.initialName,
    this.browser,
    this.themeController,
  });

  final CallSession session;
  final String initialName;

  /// Appearance preference shared with the app; owned here when omitted.
  final ThemeController? themeController;

  /// Finds nearby rooms. Only tests need to supply one.
  final RoomBrowser? browser;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initialName,
  );

  final FocusNode _nameFocus = FocusNode();
  final TextEditingController _address = TextEditingController();
  final TextEditingController _port = TextEditingController();
  final TextEditingController _code = TextEditingController();
  late final RoomBrowser _browser = widget.browser ?? RoomBrowser();
  late final bool _ownsThemeController = widget.themeController == null;
  late final ThemeController _themeController =
      widget.themeController ?? ThemeController();
  late final AppLifecycleListener _lifecycle;
  String? _nameError;
  String? _manualError;
  bool _searchFailed = false;
  bool _joining = false;
  bool _inRoom = false;

  @override
  void initState() {
    super.initState();
    // People leave the app to join the host's Wi-Fi, so look again on return.
    _lifecycle = AppLifecycleListener(
      onShow: () {
        if (!_inRoom && !_joining && !widget.session.busy) {
          unawaited(_search());
        }
      },
    );
    unawaited(_search());
  }

  @override
  void dispose() {
    if (_ownsThemeController) {
      _themeController.dispose();
    }
    _lifecycle.dispose();
    unawaited(_browser.stop());
    _name.dispose();
    _nameFocus.dispose();
    _address.dispose();
    _port.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    var failed = false;
    try {
      await _browser.start();
    } catch (_) {
      failed = true;
    }
    if (mounted) {
      setState(() => _searchFailed = failed);
    }
  }

  /// Points the person at the name field if they have not filled it in.
  bool _checkName() {
    final missing = normalizeName(_name.text) == null;
    setState(() {
      _nameError = missing ? 'Enter your name.' : null;
      _manualError = null;
    });
    if (missing) {
      _nameFocus.requestFocus();
    }
    return !missing;
  }

  /// Shows the room, pausing the search for others until it is left.
  Future<void> _openRoom({bool showConnectionSettings = false}) async {
    _inRoom = true;
    unawaited(_browser.stop());
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => RoomPage(
          session: widget.session,
          showConnectionSettingsOnOpen: showConnectionSettings,
          themeController: _themeController,
        ),
      ),
    );
    _inRoom = false;
    if (mounted) {
      unawaited(_search());
    }
  }

  Future<void> _saveName() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('display_name', _name.text.trim());
  }

  Future<void> _saveRequireCode(bool required) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool('require_room_code', required);
  }

  Future<void> _host() async {
    if (!_checkName()) {
      return;
    }
    await _saveName();
    var withHotspot = false;
    if (!await widget.session.hasLocalNetwork()) {
      if (!mounted) {
        return;
      }
      final choice = await _confirmHostWithoutNetwork();
      if (!mounted || choice == null || choice == _HostChoice.cancel) {
        return;
      }
      withHotspot = choice == _HostChoice.startWithHotspot;
    }
    final opened = await widget.session.host(
      _name.text,
      requireCode: widget.session.requireRoomCode,
      withHotspot: withHotspot,
    );
    if (!mounted || !opened) {
      return;
    }
    await _openRoom(showConnectionSettings: withHotspot);
  }

  Future<_HostChoice?> _confirmHostWithoutNetwork() {
    final canStartHotspot = widget.session.canStartHotspot;
    return showDialog<_HostChoice>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('No Wi-Fi or hotspot'),
        content: Text(
          canStartHotspot
              ? "You aren't connected to Wi-Fi and don't have a hotspot running, so no one else will be able to find or join this room. Start a hotspot now so others can connect?"
              : "You aren't connected to Wi-Fi and don't have a hotspot running, so no one else will be able to find or join this room.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(_HostChoice.cancel),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(_HostChoice.hostAnyway),
            child: const Text('Host anyway'),
          ),
          if (canStartHotspot)
            FilledButton(
              onPressed: () =>
                  Navigator.of(context).pop(_HostChoice.startWithHotspot),
              child: const Text('Start with hotspot'),
            ),
        ],
      ),
    );
  }

  Future<bool> _join({
    required String host,
    required int port,
    required String code,
  }) async {
    unawaited(_saveName());
    setState(() => _joining = true);
    final opened = await widget.session.join(
      rawName: _name.text,
      host: host,
      port: port,
      code: code,
    );
    if (!mounted) {
      if (opened) {
        await widget.session.leave();
      }
      return opened;
    }
    setState(() => _joining = false);
    if (opened) {
      await _openRoom();
    }
    return opened;
  }

  Future<void> _joinDiscovered(DiscoveredRoom room) async {
    if (!_checkName()) {
      return;
    }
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
      setState(() => widget.session.error = null);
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

  Future<void> _joinManually() async {
    if (!_checkName()) {
      return;
    }
    final host = _address.text.trim();
    final port = int.tryParse(_port.text.trim());
    if (port == null || host.isEmpty) {
      setState(() => _manualError = 'Enter the host address and port.');
      return;
    }
    await _join(host: host, port: port, code: _code.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([widget.session, _browser]),
      builder: (context, _) {
        final session = widget.session;
        final busy = _joining || session.busy;
        return Scaffold(
          drawer: AppDrawer(themeController: _themeController),
          appBar: AppBar(title: const Text('Bridle')),
          bottomNavigationBar: _buildStatus(theme),
          // Not a lazy list: the name field has to stay built so it can take
          // focus even when it is scrolled out of view.
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'A voice room for phones on the same Wi-Fi. Nothing leaves the local network.',
                  style: theme.textTheme.bodyLarge,
                ),
                const SizedBox(height: 24),
                TextField(
                  controller: _name,
                  focusNode: _nameFocus,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: 'Your name',
                    errorText: _nameError,
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (_) {
                    if (_nameError != null) {
                      setState(() => _nameError = null);
                    }
                  },
                ),
                const SizedBox(height: 24),
                Text('Rooms nearby', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                ..._buildRooms(theme, busy),
                const SizedBox(height: 8),
                _buildManualJoin(theme, busy),
                const Divider(height: 32),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Require room code'),
                  subtitle: Text(
                    session.requireRoomCode
                        ? 'People need the code shown in the room to join.'
                        : 'Anyone on this Wi-Fi can join, no code needed.',
                  ),
                  value: session.requireRoomCode,
                  onChanged: busy
                      ? null
                      : (value) {
                          setState(() => session.requireRoomCode = value);
                          unawaited(_saveRequireCode(value));
                        },
                ),
                FilledButton(
                  onPressed: busy ? null : _host,
                  child: const Text('Host a room'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Join progress or the latest error. Kept outside the scrolling content so
  /// it stays visible however far that is scrolled.
  Widget? _buildStatus(ThemeData theme) {
    final error = _manualError ?? widget.session.error;
    if (!_joining && error == null) {
      return null;
    }
    return SafeArea(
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
            : Text(error!, style: TextStyle(color: theme.colorScheme.error)),
      ),
    );
  }

  List<Widget> _buildRooms(ThemeData theme, bool busy) {
    final rooms = _browser.rooms;
    if (rooms.isEmpty) {
      return [
        Text(
          _searchFailed
              ? 'Could not look for rooms. Use Join Manually instead.'
              : 'Looking for a host on this Wi-Fi…',
        ),
      ];
    }
    return [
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
    ];
  }

  Widget _buildManualJoin(ThemeData theme, bool busy) {
    return ExpansionTile(
      title: Text('Join Manually', style: theme.textTheme.titleMedium),
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.symmetric(vertical: 8),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      shape: const Border(),
      collapsedShape: const Border(),
      children: [
        TextField(
          controller: _address,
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
          onPressed: busy ? null : _joinManually,
          child: const Text('Join'),
        ),
      ],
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
