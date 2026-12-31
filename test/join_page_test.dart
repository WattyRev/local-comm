import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:local_comm/src/call_session.dart';
import 'package:local_comm/ui/join_page.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('shows that it is joining, then why it failed', (tester) async {
    final session = _FakeSession();
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: JoinPage(session: session, name: 'Ada'),
      ),
    );
    await tester.pump();

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '192.168.1.2');
    await tester.enterText(fields.at(1), '4000');
    await tester.enterText(fields.at(2), '1234');
    final button = find.widgetWithText(FilledButton, 'Join');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();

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
    final session = _FakeSession();
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: JoinPage(session: session, name: 'Ada'),
      ),
    );
    await tester.pump();

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '192.168.1.2');
    await tester.enterText(fields.at(1), '4000');
    final button = find.widgetWithText(FilledButton, 'Join');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();

    expect(session.joinedCode, '');

    session.error = 'Could not reach the host.';
    session.answer.complete(false);
    await tester.pump();
    await tester.pump();
    expect(find.text('Could not reach the host.'), findsOneWidget);
  });
}

class _FakeSession extends CallSession {
  final Completer<bool> answer = Completer<bool>();
  String? joinedCode;

  @override
  Future<bool> join({
    required String rawName,
    required String host,
    required int port,
    required String code,
  }) {
    joinedCode = code;
    return answer.future;
  }
}
