import 'package:flutter_test/flutter_test.dart';
import 'package:framio_connect_mobile/main.dart';

void main() {
  testWidgets('App renders Framio Connect title', (WidgetTester tester) async {
    await tester.pumpWidget(const FramioMobileApp());
    expect(find.text('Framio Connect'), findsOneWidget);
  });
}
