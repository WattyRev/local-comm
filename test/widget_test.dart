import 'package:flutter_test/flutter_test.dart';
import 'package:local_comm/main.dart';

void main() {
  testWidgets('home offers hosting and joining', (tester) async {
    await tester.pumpWidget(const LocalCommApp());
    expect(find.text('Host a room'), findsOneWidget);
    expect(find.text('Rooms nearby'), findsOneWidget);
    expect(find.text('Join Manually'), findsOneWidget);
    expect(find.text('Your name'), findsOneWidget);
  });
}
