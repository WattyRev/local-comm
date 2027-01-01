import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'src/call_session.dart';
import 'src/theme_controller.dart';
import 'ui/home_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterForegroundTask.initCommunicationPort();
  final preferences = await SharedPreferences.getInstance();
  runApp(LocalCommApp(preferences: preferences));
}

class LocalCommApp extends StatefulWidget {
  const LocalCommApp({super.key, this.preferences});

  final SharedPreferences? preferences;

  @override
  State<LocalCommApp> createState() => _LocalCommAppState();
}

class _LocalCommAppState extends State<LocalCommApp> {
  static const Color _seedColor = Color(0xFF0F6E6E);

  final CallSession session = CallSession();
  late final ThemeController themeController;
  late final String initialName;

  @override
  void initState() {
    super.initState();
    themeController = ThemeController(preferences: widget.preferences);
    initialName = widget.preferences?.getString('display_name') ?? '';
    session.requireRoomCode =
        widget.preferences?.getBool('require_room_code') ?? true;
  }

  @override
  void dispose() {
    themeController.dispose();
    session.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: themeController,
      builder: (context, _) {
        return MaterialApp(
          title: 'Bridle',
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: _seedColor),
          ),
          darkTheme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: _seedColor,
              brightness: Brightness.dark,
            ),
          ),
          themeMode: themeController.themeMode,
          home: HomePage(
            session: session,
            initialName: initialName,
            themeController: themeController,
          ),
        );
      },
    );
  }
}
