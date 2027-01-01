import 'package:material_ui/material_ui.dart';

import '../src/app_version.dart';
import '../src/theme_controller.dart';
import 'settings_page.dart';

/// Left-side collapsible menu shared by the home and room pages.
///
/// Closing the drawer before pushing Settings keeps the back stack simple:
/// Settings sits on top of whichever page opened it. The app version is
/// pinned to the bottom of the menu.
class AppDrawer extends StatefulWidget {
  const AppDrawer({
    super.key,
    required this.themeController,
    this.versionLoader,
  });

  final ThemeController themeController;

  /// Loads the footer version. Only tests need to supply one.
  final Future<String?> Function()? versionLoader;

  @override
  State<AppDrawer> createState() => _AppDrawerState();
}

class _AppDrawerState extends State<AppDrawer> {
  late final Future<String?> _version =
      (widget.versionLoader ?? loadAppVersion)();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Drawer(
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                DrawerHeader(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                  ),
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: Text(
                      'Bridle',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.settings),
                  title: const Text('Settings'),
                  onTap: () {
                    final navigator = Navigator.of(context);
                    navigator.pop();
                    navigator.push(
                      MaterialPageRoute<void>(
                        builder: (_) => SettingsPage(
                          themeController: widget.themeController,
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          FutureBuilder<String?>(
            future: _version,
            builder: (context, snapshot) {
              final version = snapshot.data;
              if (version == null || version.isEmpty) {
                return const SizedBox.shrink();
              }
              return SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Version $version',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
