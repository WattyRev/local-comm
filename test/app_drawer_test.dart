import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_comm/src/app_version.dart';
import 'package:local_comm/src/theme_controller.dart';
import 'package:local_comm/ui/app_drawer.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('loadAppVersion', () {
    const channel = MethodChannel('local_comm/app_info');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('returns the native version string', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'getAppVersion');
            return 'a1b2c3d';
          });

      expect(await loadAppVersion(), 'a1b2c3d');
    });

    test('returns null when the native side is unavailable', () async {
      TestWidgetsFlutterBinding.ensureInitialized();

      expect(await loadAppVersion(), isNull);
    });

    test('returns null for an empty native version', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => '');

      expect(await loadAppVersion(), isNull);
    });
  });

  group('AppDrawer version footer', () {
    late ThemeController controller;

    setUp(() {
      controller = ThemeController();
    });

    tearDown(() {
      controller.dispose();
    });

    Future<void> pumpDrawer(
      WidgetTester tester,
      Future<String?> Function() versionLoader,
    ) async {
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            drawer: AppDrawer(
              themeController: controller,
              versionLoader: versionLoader,
            ),
            appBar: AppBar(title: const Text('Bridle')),
          ),
        ),
      );
      await tester.tap(find.byIcon(Icons.menu));
      await tester.pumpAndSettle();
    }

    testWidgets('shows the semver for an APK install', (tester) async {
      await pumpDrawer(tester, () async => '1.2.3');

      expect(find.text('Version 1.2.3'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
    });

    testWidgets('shows the commit hash for a USB install', (tester) async {
      await pumpDrawer(tester, () async => '47ee61e');

      expect(find.text('Version 47ee61e'), findsOneWidget);
    });

    testWidgets('hides the footer when no version is available', (
      tester,
    ) async {
      await pumpDrawer(tester, () async => null);

      expect(find.textContaining('Version'), findsNothing);
      expect(find.text('Settings'), findsOneWidget);
    });
  });
}
