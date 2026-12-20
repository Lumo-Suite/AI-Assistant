import 'package:ai_assistant/ledger.dart' show passwordDialog;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'password dialog validates confirmation and survives a delayed closing frame',
    (t) async {
      String? result;
      var returned = false;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await passwordDialog(context, '设置密码', create: true);
                  returned = true;
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      Future<void> open() async {
        await t.tap(find.text('打开'));
        await t.pumpAndSettle();
      }

      await open();
      final fields = find.byType(TextField);
      expect(fields, findsNWidgets(2));
      expect(
        t.widgetList<TextField>(fields).every((f) => f.obscureText),
        isTrue,
      );
      for (final pair in [
        ('短密码', '短密码'),
        ('qa-dialog-password', 'other password'),
      ]) {
        await t.enterText(fields.first, pair.$1);
        await t.enterText(fields.last, pair.$2);
        await t.tap(find.text('确定'));
        await t.pumpAndSettle();
        expect(find.text('请检查密码长度和输入'), findsOneWidget);
        expect(returned, isFalse);
      }
      await t.enterText(fields.last, 'qa-dialog-password');
      await t.tap(find.text('确定'));
      await t.idle();
      // Suspend frame delivery while the route is still exiting.
      await t.binding.delayed(const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(result, 'qa-dialog-password');
      await open();
      expect(find.text('qa-dialog-password'), findsNothing);
      await t.enterText(fields.first, 'cancelled-password');
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect(result, isNull);
      await open();
      expect(find.text('cancelled-password'), findsNothing);
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
    },
  );
}
