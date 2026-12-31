import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:local_comm/src/call_session.dart';
import 'package:local_comm/src/mesh.dart';
import 'package:local_comm/src/music.dart';
import 'package:local_comm/ui/room_page.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> pumpRoom(WidgetTester tester, CallSession session) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: RoomPage(session: session)));
  }

  FilledButton button(WidgetTester tester, String label) =>
      tester.widget<FilledButton>(
        find.ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate((widget) => widget is FilledButton),
        ),
      );

  testWidgets('starts muted by default', (tester) async {
    final session = _FakeSession();
    await pumpRoom(tester, session);
    expect(session.muted, isTrue);
    expect(button(tester, 'Unmute').onPressed, isNotNull);
  });

  testWidgets('disables the mute button until the host allows speaking', (
    tester,
  ) async {
    final session = _FakeSession()
      ..muted = true
      ..canSpeak = false;
    await pumpRoom(tester, session);
    expect(button(tester, 'Muted by host').onPressed, isNull);
    expect(find.textContaining('The host has muted you'), findsOneWidget);
    expect(find.text('Allow everyone to speak'), findsNothing);
    expect(find.byTooltip('Stop Bob from speaking'), findsNothing);
    await session.setMuted(false);
    expect(session.muted, isTrue);

    session.canSpeak = true;
    session.refresh();
    await tester.pump();
    expect(button(tester, 'Unmute').onPressed, isNotNull);
    await tester.tap(find.text('Unmute'));
    await tester.pump();
    expect(session.muted, isFalse);
    expect(find.text('Mute'), findsOneWidget);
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

  testWidgets('host displays address with port', (tester) async {
    final session = _FakeSession()
      ..isHost = true
      ..addresses = const ['192.168.68.86']
      ..port = 43210;
    await pumpRoom(tester, session);

    expect(find.text('192.168.68.86:43210'), findsOneWidget);
  });

  testWidgets('audio output button toggles speaker, earpiece, and headsets', (
    tester,
  ) async {
    final session = _FakeSession();
    await pumpRoom(tester, session);

    // Without headphones, toggles between Speaker and Earpiece.
    expect(find.text('Speaker'), findsOneWidget);
    await tester.tap(find.text('Speaker'));
    await tester.pump();
    expect(find.text('Earpiece'), findsOneWidget);

    // Connecting Bluetooth switches automatically and toggles with Speaker.
    session.setConnectedHeadsetForTesting(AudioOutput.bluetooth);
    await tester.pump();
    expect(find.text('Bluetooth'), findsOneWidget);
    await tester.tap(find.text('Bluetooth'));
    await tester.pump();
    expect(find.text('Speaker'), findsOneWidget);
    await tester.tap(find.text('Speaker'));
    await tester.pump();
    expect(find.text('Bluetooth'), findsOneWidget);

    // Connecting wired headphones shows Headphones; unplugging falls back to Speaker.
    session.setConnectedHeadsetForTesting(AudioOutput.headphones);
    await tester.pump();
    expect(find.text('Headphones'), findsOneWidget);

    session.setConnectedHeadsetForTesting(null);
    await tester.pump();
    expect(find.text('Speaker'), findsOneWidget);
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
      expect(find.textContaining('Use headphones'), findsOneWidget);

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
}

class _FakeSession extends CallSession {
  bool bobCanSpeak = true;
  bool bobSharing = false;
  bool _everyone = true;

  void refresh() => notifyListeners();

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
}
