import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../src/theme_controller.dart';

/// Lets the user force light or dark mode, or follow the system setting.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.themeController});

  /// Shared with the app when supplied; otherwise this page owns one.
  final ThemeController? themeController;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final bool _ownsController = widget.themeController == null;
  late final ThemeController _controller =
      widget.themeController ?? ThemeController();

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text('Appearance', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              _themeTile(
                ThemeMode.system,
                'System default',
                "Match your device's light or dark setting.",
                Icons.brightness_auto,
              ),
              _themeTile(
                ThemeMode.light,
                'Light',
                'Always use light.',
                Icons.light_mode,
              ),
              _themeTile(
                ThemeMode.dark,
                'Dark',
                'Always use dark.',
                Icons.dark_mode,
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _themeTile(
    ThemeMode mode,
    String title,
    String subtitle,
    IconData icon,
  ) {
    final selected = _controller.themeMode == mode;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      selected: selected,
      trailing: selected ? const Icon(Icons.check) : null,
      onTap: () => unawaited(_controller.setThemeMode(mode)),
    );
  }
}
