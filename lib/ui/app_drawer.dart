import 'package:material_ui/material_ui.dart';

import '../src/theme_controller.dart';
import 'settings_page.dart';

/// Left-side collapsible menu shared by the home and room pages.
///
/// Closing the drawer before pushing Settings keeps the back stack simple:
/// Settings sits on top of whichever page opened it.
class AppDrawer extends StatelessWidget {
  const AppDrawer({super.key, required this.themeController});

  final ThemeController themeController;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Drawer(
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
                  builder: (_) =>
                      SettingsPage(themeController: themeController),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
