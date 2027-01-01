import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:local_comm/src/call_session.dart';
import 'package:local_comm/src/mesh.dart';
import 'package:local_comm/src/music.dart';
import 'package:local_comm/ui/room_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<void> pumpRoom(WidgetTester tester, CallSession session) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: RoomPage(session: session)));
  }

  // The microphone switch comes first, then the speaker switch.
  Switch micSwitch(WidgetTester tester) =>
      tester.widget<Switch>(find.byType(Switch).at(0));
  Switch speakerSwitch(WidgetTester tester) =>
      tester.widget<Switch>(find.byType(Switch).at(1));

  testWidgets('starts muted by default', (tester) async {
    final session = _FakeSession();
    await pumpRoom(tester, session);
    expect(session.muted, isTrue);
    expect(micSwitch(tester).value, isFalse);
    expect(micSwitch(tester).onChanged, isNotNull);
  });

  testWidgets('orders controls, music, people, then leave', (tester) async {
    final session = _FakeSession()..code = '1234';
    await pumpRoom(tester, session);
    expect(find.text('Code 1234'), findsOneWidget);
    expect(find.byTooltip('Connection settings'), findsNothing);
    final tops = [
      for (final label in ['My controls', 'Music', 'People', 'Leave'])
        tester.getTopLeft(find.text(label)).dy,
    ];
    expect(tops, [...tops]..sort());
  });

  testWidgets('asks before leaving', (tester) async {
    final session = _FakeSession();
    await pumpRoom(tester, session);

    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    expect(find.text('Leave room?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Leave room?'), findsNothing);
    expect(session.leaveCalls, 0);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Leave room?'), findsOneWidget);
    expect(session.leaveCalls, 0);
    await tester.tap(find.text('Leave').last);
    await tester.pumpAndSettle();
    expect(session.leaveCalls, 1);
    expect(find.byType(RoomPage), findsNothing);
  });

  testWidgets('fits a narrow phone with large text', (tester) async {
    final session = _FakeSession()
      ..code = '1234'
      ..isHost = true
      ..canSpeak = false;
    await pumpRoom(tester, session);
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('disables the mute switch until the host allows speaking', (
    tester,
  ) async {
    final session = _FakeSession()
      ..muted = true
      ..canSpeak = false;
    await pumpRoom(tester, session);
    expect(find.text('Muted by host'), findsOneWidget);
    expect(micSwitch(tester).onChanged, isNull);
    expect(find.textContaining('The host has muted you'), findsOneWidget);
    expect(find.text('Allow everyone to speak'), findsNothing);
    expect(find.byTooltip('Stop Bob from speaking'), findsNothing);
    await session.setMuted(false);
    expect(session.muted, isTrue);

    session.canSpeak = true;
    session.refresh();
    await tester.pump();
    await tester.tap(find.byType(Switch).at(0));
    await tester.pump();
    expect(session.muted, isFalse);
    expect(micSwitch(tester).value, isTrue);
    await tester.tap(find.text('Muted'));
    await tester.pump();
    expect(session.muted, isTrue);
  });

  testWidgets('host can control one person or everyone', (tester) async {
    final session = _FakeSession()..isHost = true;
    await pumpRoom(tester, session);

    await tester.tap(find.byTooltip('Stop Bob from speaking'));
    await tester.pump();
    expect(session.bobCanSpeak, isFalse);
    expect(find.textContaining('Muted by you'), findsOneWidget);
    await tester.tap(find.byTooltip('Allow Bob to speak'));
    await tester.pump();
    expect(session.bobCanSpeak, isTrue);

    await tester.tap(find.text('Allow everyone to speak'));
    await tester.pump();
    expect(session.everyoneCanSpeak, isFalse);
  });

  testWidgets('shows an open room when there is no code', (tester) async {
    final session = _FakeSession()..isHost = true;
    await pumpRoom(tester, session);
    expect(find.text('Open room'), findsOneWidget);
    expect(find.textContaining('Code '), findsNothing);
  });

  testWidgets('host can turn the room code off and on behind the cog', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final session = _FakeSession()
      ..isHost = true
      ..code = '1234';
    await pumpRoom(tester, session);
    expect(find.text('Code 1234'), findsOneWidget);

    await tester.tap(find.byTooltip('Connection settings'));
    await tester.pumpAndSettle();
    expect(find.text('Require room code'), findsOneWidget);
    expect(find.text('People need code 1234 to join.'), findsOneWidget);

    await tester.tap(find.text('Require room code'));
    await tester.pump();
    expect(session.requiresCode, isFalse);
    expect(session.code, isNull);
    expect(
      find.text('Anyone on this Wi-Fi can join, no code needed.'),
      findsOneWidget,
    );
    expect(find.text('Open room'), findsOneWidget);

    await tester.tap(find.text('Require room code'));
    await tester.pump();
    expect(session.requiresCode, isTrue);
    expect(session.code, '1234');
    expect(find.text('Code 1234'), findsOneWidget);
  });

  testWidgets('host finds address with port behind the cog', (tester) async {
    final session = _FakeSession()
      ..isHost = true
      ..addresses = const ['192.168.68.86']
      ..port = 43210;
    await pumpRoom(tester, session);

    expect(find.text('192.168.68.86:43210'), findsNothing);
    await tester.tap(find.byTooltip('Connection settings'));
    await tester.pumpAndSettle();
    expect(find.text('192.168.68.86:43210'), findsOneWidget);
  });

  testWidgets('host can share and copy the browser link with or without code', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    final session = _FakeSession()
      ..isHost = true
      ..code = '1234'
      ..addresses = const ['192.168.68.86', '10.0.0.5']
      ..port = 43210;
    await pumpRoom(tester, session);

    await tester.tap(find.byTooltip('Connection settings'));
    await tester.pumpAndSettle();

    expect(find.text('Listen in a browser'), findsOneWidget);
    expect(find.text('http://192.168.68.86:43210/#code=1234'), findsOneWidget);

    await tester.tap(find.text('Copy link'));
    await tester.pump();
    expect(copied, 'http://192.168.68.86:43210/#code=1234');
    expect(find.text('Copied'), findsOneWidget);

    // Switching the address updates the link and resets the Copied state.
    await tester.tap(find.text('10.0.0.5'));
    await tester.pump();
    expect(find.text('http://10.0.0.5:43210/#code=1234'), findsOneWidget);
    expect(find.text('Copy link'), findsOneWidget);

    // Turning off the room code drops the #code fragment.
    await tester.tap(find.text('Require room code'));
    await tester.pump();
    expect(find.text('http://10.0.0.5:43210/'), findsOneWidget);

    await tester.tap(find.text('Copy link'));
    await tester.pump();
    expect(copied, 'http://10.0.0.5:43210/');
  });

  testWidgets('speaker switch toggles speaker, earpiece, and headsets', (
    tester,
  ) async {
    final session = _FakeSession();
    await pumpRoom(tester, session);

    // Without headphones, switches between Earpiece and Speaker.
    expect(speakerSwitch(tester).value, isTrue);
    expect(find.text('Speaker'), findsOneWidget);
    await tester.tap(find.text('Earpiece'));
    await tester.pump();
    expect(session.audioOutput, AudioOutput.earpiece);
    expect(speakerSwitch(tester).value, isFalse);

    // Connecting Bluetooth takes over the private side automatically.
    session.setConnectedHeadsetForTesting(AudioOutput.bluetooth);
    await tester.pump();
    expect(find.text('Earpiece'), findsNothing);
    expect(find.text('Bluetooth'), findsOneWidget);
    expect(speakerSwitch(tester).value, isFalse);
    await tester.tap(find.byType(Switch).at(1));
    await tester.pump();
    expect(session.audioOutput, AudioOutput.speaker);
    await tester.tap(find.byType(Switch).at(1));
    await tester.pump();
    expect(session.audioOutput, AudioOutput.bluetooth);

    // Wired headphones show Headphones; unplugging falls back to Speaker.
    session.setConnectedHeadsetForTesting(AudioOutput.headphones);
    await tester.pump();
    expect(find.text('Headphones'), findsOneWidget);
    expect(speakerSwitch(tester).value, isFalse);

    session.setConnectedHeadsetForTesting(null);
    await tester.pump();
    expect(find.text('Earpiece'), findsOneWidget);
    expect(speakerSwitch(tester).value, isTrue);
  });

  group('music', () {
    const channel = MethodChannel('local_comm/music');
    late List<MethodCall> calls;

    setUp(() {
      calls = [];
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return switch (call.method) {
              'canCapture' || 'startCapture' || 'setMicMuted' => true,
              'listApps' => [
                {'package': 'player', 'label': 'Player'},
              ],
              _ => null,
            };
          });
    });

    Future<void> event(WidgetTester tester, String method, Object? value) {
      return tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(MethodCall(method, value)),
        (_) {},
      );
    }

    testWidgets('shares a chosen app and adjusts both levels', (tester) async {
      final session = _FakeSession();
      await pumpRoom(tester, session);
      await tester.tap(find.text('Share music'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('From another app'));
      await tester.pumpAndSettle();
      expect(find.text('Any app'), findsOneWidget);
      await tester.tap(find.text('Player'));
      await tester.pumpAndSettle();

      expect(
        calls.singleWhere((call) => call.method == 'startCapture').arguments,
        {'package': 'player'},
      );
      expect(find.text('Music level: 50%'), findsOneWidget);
      expect(find.text('Microphone level: 100%'), findsOneWidget);
      expect(find.textContaining('Use headphones'), findsNothing);

      await session.music.setLevels(music: 0.2);
      await tester.pump();
      expect(find.text('Music level: 20%'), findsOneWidget);
      expect(find.text('Microphone level: 100%'), findsOneWidget);
      final sent = calls.last.arguments as Map;
      expect(sent['music'], closeTo(0.04, 0.0001));
      expect(sent['mic'], 1);

      await event(tester, 'silent', true);
      await tester.pump();
      expect(find.textContaining('may not allow sharing'), findsOneWidget);
    });

    testWidgets('plays files in order and stops after the last', (
      tester,
    ) async {
      final session = _FakeSession();
      await pumpRoom(tester, session);
      await session.shareFiles(const [
        MusicFile(uri: 'one', name: 'One.mp3'),
        MusicFile(uri: 'two', name: 'Two.mp3'),
      ]);
      await tester.pump();
      expect(find.text('One.mp3 (1 of 2)'), findsOneWidget);
      await tester.tap(find.byTooltip('Next file'));
      expect(calls.last.method, 'skipTo');
      expect(calls.last.arguments, {'index': 1});

      await event(tester, 'fileState', {'index': 1, 'playing': false});
      await tester.pump();
      expect(find.text('Two.mp3 (2 of 2)'), findsOneWidget);
      expect(find.byTooltip('Play music'), findsOneWidget);

      await event(tester, 'fileState', {'index': -1, 'playing': false});
      await tester.pumpAndSettle();
      expect(find.text('Share music'), findsOneWidget);
    });

    testWidgets('marks the sharer and blocks a second one', (tester) async {
      final session = _FakeSession()..bobSharing = true;
      await pumpRoom(tester, session);
      expect(find.byTooltip('Sharing music'), findsOneWidget);
      expect(find.text('Bob is sharing music.'), findsOneWidget);
      expect(find.text('Share music'), findsNothing);
    });
  });

  test('detectHeadset identifies Bluetooth and wired audio outputs', () {
    expect(
      VoiceMesh.detectHeadset([
        MediaDeviceInfo(
          deviceId: 'speaker',
          groupId: 'speaker',
          kind: 'audiooutput',
          label: 'Speakerphone',
        ),
      ]),
      isNull,
    );
    expect(
      VoiceMesh.detectHeadset([
        MediaDeviceInfo(
          deviceId: 'wired-headset',
          groupId: 'wired-headset',
          kind: 'audiooutput',
          label: 'Wired Headset',
        ),
      ]),
      AudioOutput.headphones,
    );
    expect(
      VoiceMesh.detectHeadset([
        MediaDeviceInfo(
          deviceId: 'wired-headset',
          groupId: 'wired-headset',
          kind: 'audiooutput',
          label: 'Wired Headset',
        ),
        MediaDeviceInfo(
          deviceId: 'bluetooth',
          groupId: 'BluetoothHFP',
          kind: 'audiooutput',
          label: 'AirPods',
        ),
      ]),
      AudioOutput.bluetooth,
    );
  });

  testWidgets('returns to home page when the room closes', (tester) async {
    final session = _FakeSession();
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => RoomPage(session: session),
                    ),
                  );
                },
                child: const Text('Open room'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open room'));
    await tester.pumpAndSettle();
    expect(find.byType(RoomPage), findsOneWidget);

    // Also open a dialog on top of RoomPage to ensure everything pops back.
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    expect(find.text('Leave room?'), findsOneWidget);

    session.roomClosed = true;
    session.refresh();
    await tester.pumpAndSettle();

    expect(find.byType(RoomPage), findsNothing);
    expect(find.text('Leave room?'), findsNothing);
    expect(find.text('Open room'), findsOneWidget);
  });
}

class _FakeSession extends CallSession {
  bool bobCanSpeak = true;
  bool bobSharing = false;
  bool _everyone = true;
  int leaveCalls = 0;

  void refresh() => notifyListeners();

  @override
  Future<void> leave() async => leaveCalls++;

  @override
  bool get canShareMusic => true;

  @override
  String? get musicSharerName => bobSharing ? 'Bob' : null;

  @override
  Future<String?> shareApp(MusicApp? app) async {
    await music.startApp(app);
    return null;
  }

  @override
  Future<String?> shareFiles(List<MusicFile> files) async {
    await music.startFiles(files);
    return null;
  }

  @override
  Future<void> stopMusic() => music.stop();

  @override
  List<PeerStatus> get peers => [
    PeerStatus(
      id: 'bob',
      name: 'Bob',
      link: 'Connected',
      muted: !bobCanSpeak,
      speaking: false,
      canSpeak: bobCanSpeak,
      sharingMusic: bobSharing,
    ),
  ];

  @override
  bool get everyoneCanSpeak => _everyone;

  @override
  void setPeerCanSpeak(String peerId, bool allowed) {
    bobCanSpeak = allowed;
    notifyListeners();
  }

  @override
  void setEveryoneCanSpeak(bool allowed) {
    _everyone = allowed;
    bobCanSpeak = allowed;
    notifyListeners();
  }

  @override
  Future<void> setRequireCode(bool required) async {
    requireRoomCode = required;
    code = required ? '1234' : null;
    notifyListeners();
  }
}
