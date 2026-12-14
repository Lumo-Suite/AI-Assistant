import 'package:ai_assistant/ledger_data.dart';
import 'package:ai_assistant/mail_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('register, encrypt, review and cancel a test inbox', (
    tester,
  ) async {
    expect(await mailStatus(), isNull, reason: 'Requires an empty test inbox');
    await connectMail(
      ('test.invalid', 'test@example.invalid', 'sample'),
      fetch: (p, checkpoint) async {
        final row = Bill(DateTime(2026, 12, 15), '交通', -200, '测试');
        p.rows[row.id] = row;
      },
    );
    try {
      final status = (await mailStatus())!;
      expect(status.count, 1);
      expect(status.login.$1, 'test.invalid');
      await acknowledgeMail(status.plan);
      expect((await mailStatus())!.count, 0);
    } finally {
      await disconnectMail();
    }
    expect(await mailStatus(), isNull);
  });
}
