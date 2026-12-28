import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shopbill_app/core/theme/app_theme.dart';
import 'package:shopbill_app/features/dashboard/dashboard_charts.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

void main() {
  testWidgets('dashboard charts render cleanly with empty and populated data', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildShopBillTheme(),
        home: const Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                DailyGroupedBarChart(
                  series: [
                    DailySeriesPoint(
                      date: '2026-12-19',
                      salesPaise: 120000,
                      purchasesPaise: 80000,
                      expensesPaise: 15000,
                    ),
                    DailySeriesPoint(
                      date: '2026-12-20',
                      salesPaise: 0,
                      purchasesPaise: 0,
                      expensesPaise: 0,
                    ),
                  ],
                ),
                SalesPurchaseDonutChart(
                  salesPaise: 120000,
                  purchasesPaise: 80000,
                  expensesPaise: 15000,
                ),
                MiniSparkline(
                  values: [10000, 40000, 25000, 60000],
                  color: ShopBillColors.primary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.text('Sales'), findsWidgets);
    expect(find.text('Purchase'), findsWidgets);
    expect(find.text('Expense'), findsWidgets);
    expect(find.text('Total Flow'), findsOneWidget);
    expect(find.text('₹2.1k'), findsOneWidget);
  });
}
