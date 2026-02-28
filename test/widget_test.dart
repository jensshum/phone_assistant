import 'package:flutter_test/flutter_test.dart';
import 'package:gemini_voice_chat/main.dart';

void main() {
  testWidgets('App renders', (WidgetTester tester) async {
    await tester.pumpWidget(const GeminiVoiceChatApp());
    expect(find.text('Gemini Voice Chat'), findsOneWidget);
  });
}
