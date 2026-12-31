import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:local_comm/src/call_session.dart';
import 'package:local_comm/src/mesh.dart';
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
  bool _everyone = true;

  void refresh() => notifyListeners();

  @override
  List<PeerStatus> get peers => [
    PeerStatus(
      id: 'bob',
      name: 'Bob',
      link: 'Connected',
      muted: !bobCanSpeak,
      speaking: false,
      canSpeak: bobCanSpeak,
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
