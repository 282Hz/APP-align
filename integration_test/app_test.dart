import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:align_notes/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('launch local workspace', (tester) async {
    await app.main();
    await tester.pumpAndSettle();
    expect(find.text('전체'), findsOneWidget);
  });
}
