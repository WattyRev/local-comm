import 'package:flutter_test/flutter_test.dart';
import 'package:local_comm/main.dart';
import 'package:local_comm/src/call_session.dart';
import 'package:local_comm/src/theme_controller.dart';
import 'package:local_comm/ui/room_page.dart';
import 'package:local_comm/ui/settings_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('ThemeController', () {
    test('defaults to system when nothing is stored', () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();

      final controller = ThemeController(preferences: preferences);

      expect(controller.themeMode, ThemeMode.system);
      controller.dispose();
    });

    test('loads the stored mode and persists changes', () async {
      SharedPreferences.setMockInitialValues({'theme_mode': 'dark'});
      final preferences = await SharedPreferences.getInstance();
      final controller = ThemeController(preferences: preferences);
      expect(controller.themeMode, ThemeMode.dark);

      var notifications = 0;
      controller.addListener(() => notifications++);
      await controller.setThemeMode(ThemeMode.light);

      expect(controller.themeMode, ThemeMode.light);
      expect(preferences.getString('theme_mode'), 'light');
      expect(notifications, 1);
      controller.dispose();
    });

    test('treats unknown stored values as system', () async {
      SharedPreferences.setMockInitialValues({'theme_mode': 'sepia'});
      final preferences = await SharedPreferences.getInstance();

      final controller = ThemeController(preferences: preferences);

      expect(controller.themeMode, ThemeMode.system);
      controller.dispose();
    });
  });

  testWidgets('app follows the system setting by default', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();

    await tester.pumpWidget(LocalCommApp(preferences: preferences));
    await tester.pump();

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.themeMode, ThemeMode.system);
    expect(app.theme, isNotNull);
    expect(app.darkTheme, isNotNull);
    expect(app.darkTheme!.colorScheme.brightness, Brightness.dark);
  });

  testWidgets('home drawer opens Settings and Dark applies and persists', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();

    await tester.pumpWidget(LocalCommApp(preferences: preferences));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(find.text('System default'), findsOneWidget);
    expect(find.text('Light'), findsOneWidget);
    expect(find.text('Dark'), findsOneWidget);

    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.themeMode, ThemeMode.dark);
    expect(preferences.getString('theme_mode'), 'dark');
    expect(find.byIcon(Icons.check), findsOneWidget);
  });

  testWidgets('room drawer opens Settings and Light applies', (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final controller = ThemeController(preferences: preferences);
    addTearDown(controller.dispose);
    final session = CallSession();
    addTearDown(session.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: RoomPage(session: session, themeController: controller),
      ),
    );
    await tester.pump();

    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);

    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();

    expect(controller.themeMode, ThemeMode.light);
    expect(preferences.getString('theme_mode'), 'light');
  });
}
