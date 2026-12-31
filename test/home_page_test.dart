import 'package:flutter_test/flutter_test.dart';
import 'package:local_comm/src/call_session.dart';
import 'package:local_comm/src/hotspot.dart';
import 'package:local_comm/ui/home_page.dart';
import 'package:local_comm/ui/room_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpHome(WidgetTester tester, _FakeSession session) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(session: session, initialName: 'Alice'),
      ),
    );
  }

  testWidgets('hosts immediately when Wi-Fi or hotspot is active', (
    tester,
  ) async {
    final session = _FakeSession(localNetwork: true);
    await pumpHome(tester, session);

    await tester.tap(find.text('Host a room'));
    await tester.pumpAndSettle();

    expect(find.text('No Wi-Fi or hotspot'), findsNothing);
    expect(session.hostCalls, 1);
    expect(session.lastWithHotspot, isFalse);
    expect(find.byType(RoomPage), findsOneWidget);
  });

  testWidgets('warns when offline and allows canceling', (tester) async {
    final session = _FakeSession(localNetwork: false);
    await pumpHome(tester, session);

    await tester.tap(find.text('Host a room'));
    await tester.pumpAndSettle();

    expect(find.text('No Wi-Fi or hotspot'), findsOneWidget);
    expect(find.text('Start with hotspot'), findsOneWidget);
    expect(find.text('Host anyway'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(session.hostCalls, 0);
    expect(find.byType(RoomPage), findsNothing);
  });

  testWidgets('hosts without hotspot when choosing Host anyway', (
    tester,
  ) async {
    final session = _FakeSession(localNetwork: false);
    await pumpHome(tester, session);

    await tester.tap(find.text('Host a room'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Host anyway'));
    await tester.pumpAndSettle();

    expect(session.hostCalls, 1);
    expect(session.lastWithHotspot, isFalse);
    expect(find.byType(RoomPage), findsOneWidget);
    expect(find.text('Address'), findsNothing);
  });

  testWidgets(
    'starts with hotspot and opens connection settings automatically',
    (tester) async {
      final session = _FakeSession(localNetwork: false);
      await pumpHome(tester, session);

      await tester.tap(find.text('Host a room'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Start with hotspot'));
      await tester.pumpAndSettle();

      expect(session.hostCalls, 1);
      expect(session.lastWithHotspot, isTrue);
      expect(find.byType(RoomPage), findsOneWidget);
      expect(find.text('Address'), findsOneWidget);
      expect(find.textContaining('Bridle-Hotspot'), findsOneWidget);
    },
  );

  testWidgets('omits Start with hotspot when platform cannot start one', (
    tester,
  ) async {
    final session = _FakeSession(localNetwork: false, hotspotSupported: false);
    await pumpHome(tester, session);

    await tester.tap(find.text('Host a room'));
    await tester.pumpAndSettle();

    expect(find.text('No Wi-Fi or hotspot'), findsOneWidget);
    expect(find.text('Start with hotspot'), findsNothing);
    expect(find.text('Host anyway'), findsOneWidget);
  });
}

class _FakeSession extends CallSession {
  _FakeSession({required this.localNetwork, this.hotspotSupported = true});

  final bool localNetwork;
  final bool hotspotSupported;
  int hostCalls = 0;
  bool? lastWithHotspot;

  @override
  bool get canStartHotspot => hotspotSupported;

  @override
  Future<bool> hasLocalNetwork() async => localNetwork;

  @override
  Future<bool> host(
    String rawName, {
    bool requireCode = true,
    bool withHotspot = false,
  }) async {
    hostCalls++;
    lastWithHotspot = withHotspot;
    isHost = true;
    code = requireCode ? '1234' : null;
    if (withHotspot) {
      hotspotRunning = true;
      hotspot = const HotspotCredentials(
        ssid: 'Bridle-Hotspot',
        password: 'password123',
      );
    }
    notifyListeners();
    return true;
  }
}
