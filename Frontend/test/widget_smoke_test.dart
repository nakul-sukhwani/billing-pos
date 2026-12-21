import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopbill_app/core/i18n/strings.dart';
import 'package:shopbill_app/core/theme/app_theme.dart';

void main() {
  testWidgets('theme builds cleanly and bilingual strings resolve', (
    tester,
  ) async {
    const en = S(AppLang.en);
    const hi = S(AppLang.hi);
    expect(en.t('save_print'), 'Save & Print');
    expect(hi.t('save_print'), 'सेव और प्रिंट');

    await tester.pumpWidget(
      MaterialApp(
        theme: buildShopBillTheme(),
        home: Scaffold(
          body: FilledButton(onPressed: () {}, child: Text(en.t('save_bill'))),
        ),
      ),
    );
    expect(find.text('Save Bill'), findsOneWidget);
  });
}
