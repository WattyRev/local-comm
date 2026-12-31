import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_comm/src/call_session.dart';
import 'package:local_comm/src/discovery.dart';
import 'package:local_comm/src/hotspot.dart';
import 'package:local_comm/ui/home_page.dart';
import 'package:local_comm/ui/room_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpHome(
    WidgetTester tester,
    _FakeSession session, {
    String name = 'Alice',
    _FakeBrowser? browser,
  }) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          session: session,
          initialName: name,
          browser: browser ?? _FakeBrowser(),
        ),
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

  const openRoom = DiscoveredRoom(
    name: 'Bob',
    host: '192.168.1.2',
    port: 4000,
    requiresCode: false,
  );
  const codedRoom = DiscoveredRoom(name: 'Cy', host: '192.168.1.3', port: 4001);

  Future<void> fillManualJoin(WidgetTester tester, {String? code}) async {
    await tester.tap(find.text('Join Manually'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Host address'),
      '192.168.1.2',
    );
    await tester.enterText(find.widgetWithText(TextField, 'Port'), '4000');
    if (code != null) {
      await tester.enterText(
        find.widgetWithText(TextField, 'Room code (if required)'),
        code,
      );
    }
  }

  testWidgets('lists rooms as they are found and joins an open one', (
    tester,
  ) async {
    final session = _FakeSession(localNetwork: true);
    final browser = _FakeBrowser();
    await pumpHome(tester, session, browser: browser);
    expect(find.text('Looking for a host on this Wi-Fi…'), findsOneWidget);

    browser.show([openRoom, codedRoom]);
    await tester.pump();
    expect(find.text('Looking for a host on this Wi-Fi…'), findsNothing);
    expect(find.text('Cy'), findsOneWidget);

    await tester.tap(find.text('Bob'));
    session.answer.complete(true);
    await tester.pumpAndSettle();

    expect(session.joinedHost, '192.168.1.2');
    expect(session.joinedCode, '');
    expect(find.byType(RoomPage), findsOneWidget);
  });

  testWidgets('asks for the code before joining a coded room', (tester) async {
    final session = _FakeSession(localNetwork: true);
    final browser = _FakeBrowser()..show([codedRoom]);
    await pumpHome(tester, session, browser: browser);

    await tester.tap(find.text('Cy'));
    await tester.pumpAndSettle();
    expect(session.joinedCode, isNull);

    await tester.enterText(find.widgetWithText(TextField, 'Room code'), '1234');
    await tester.tap(find.widgetWithText(FilledButton, 'Join'));
    session.answer.complete(true);
    await tester.pumpAndSettle();

    expect(session.joinedCode, '1234');
    expect(find.byType(RoomPage), findsOneWidget);
  });

  testWidgets('pauses the search in a room and resumes it afterwards', (
    tester,
  ) async {
    final session = _FakeSession(localNetwork: true);
    final browser = _FakeBrowser()..show([openRoom]);
    await pumpHome(tester, session, browser: browser);
    expect(browser.running, isTrue);

    await tester.tap(find.text('Bob'));
    session.answer.complete(true);
    await tester.pumpAndSettle();
    expect(browser.running, isFalse);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(browser.running, isTrue);
    expect(browser.starts, 2);
  });

  testWidgets('searches again when the app returns to the foreground', (
    tester,
  ) async {
    final browser = _FakeBrowser();
    await pumpHome(tester, _FakeSession(localNetwork: true), browser: browser);
    expect(browser.starts, 1);

    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(browser.starts, 2);
  });

  testWidgets('points at the name field when joining without a name', (
    tester,
  ) async {
    final session = _FakeSession(localNetwork: true);
    final browser = _FakeBrowser()..show([openRoom]);
    await pumpHome(tester, session, name: '', browser: browser);

    await tester.tap(find.text('Bob'));
    await tester.pumpAndSettle();

    final name = find.widgetWithText(TextField, 'Your name');
    expect(session.joinedCode, isNull);
    expect(find.text('Enter your name.'), findsOneWidget);
    expect(tester.widget<TextField>(name).focusNode!.hasFocus, isTrue);

    await tester.enterText(name, 'Ada');
    await tester.pumpAndSettle();
    expect(find.text('Enter your name.'), findsNothing);
  });

  testWidgets('says so when it cannot search', (tester) async {
    await pumpHome(
      tester,
      _FakeSession(localNetwork: true),
      browser: _FakeBrowser(fails: true),
    );
    await tester.pump();
    expect(
      find.text('Could not look for rooms. Use Join Manually instead.'),
      findsOneWidget,
    );
  });

  testWidgets('keeps manual joining collapsed until it is opened', (
    tester,
  ) async {
    await pumpHome(tester, _FakeSession(localNetwork: true));
    expect(find.text('Host address'), findsNothing);

    await tester.tap(find.text('Join Manually'));
    await tester.pumpAndSettle();
    expect(find.text('Host address'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Join'));
    await tester.pump();
    expect(find.text('Enter the host address and port.'), findsOneWidget);
  });

  testWidgets('shows that it is joining, then why it failed', (tester) async {
    final session = _FakeSession(localNetwork: true);
    await pumpHome(tester, session);
    await fillManualJoin(tester, code: '1234');
    final button = find.widgetWithText(FilledButton, 'Join');
    await tester.tap(button);
    await tester.pump();

    expect(session.joinedCode, '1234');
    expect(find.text('Joining…'), findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);

    session.error = 'Could not reach the host.';
    session.answer.complete(false);
    await tester.pump();
    await tester.pump();

    expect(find.text('Joining…'), findsNothing);
    expect(find.text('Could not reach the host.'), findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
  });

  testWidgets('manual join sends a blank code for an open room', (
    tester,
  ) async {
    final session = _FakeSession(localNetwork: true);
    await pumpHome(tester, session);
    await fillManualJoin(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Join'));
    await tester.pump();

    expect(session.joinedCode, '');
    session.answer.complete(false);
    await tester.pump();
  });
}

class _FakeBrowser extends RoomBrowser {
  _FakeBrowser({this.fails = false});

  final bool fails;
  List<DiscoveredRoom> _found = const [];
  bool running = false;
  int starts = 0;

  @override
  List<DiscoveredRoom> get rooms => _found;

  void show(List<DiscoveredRoom> rooms) {
    _found = rooms;
    notifyListeners();
  }

  @override
  Future<void> start() async {
    starts++;
    if (fails) {
      throw StateError('No search available.');
    }
    running = true;
  }

  @override
  Future<void> stop() async {
    running = false;
  }
}

class _FakeSession extends CallSession {
  _FakeSession({required this.localNetwork, this.hotspotSupported = true});

  final bool localNetwork;
  final bool hotspotSupported;
  int hostCalls = 0;
  bool? lastWithHotspot;
  final Completer<bool> answer = Completer<bool>();
  String? joinedHost;
  String? joinedCode;

  @override
  Future<bool> join({
    required String rawName,
    required String host,
    required int port,
    required String code,
  }) {
    joinedHost = host;
    joinedCode = code;
    return answer.future;
  }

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
