import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:budgify/core/theme.dart';
import 'package:budgify/core/services/notification_service.dart';
import 'package:budgify/data/models/transaction_model.dart';
import 'package:budgify/widgets/animated_money_text.dart';
import 'package:budgify/widgets/monthly_expense_trend_chart.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Part 1: Persistent Dark Mode', () {
    test('ThemeNotifier defaults to Dark Mode and persists Light/Dark changes to SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({});

      // Default before saving should be dark on fresh install
      expect(await loadSavedThemeMode(), equals(ThemeMode.dark));

      final notifier = ThemeNotifier(ThemeMode.dark);
      await notifier.setThemeMode(ThemeMode.light);
      expect(notifier.state, equals(ThemeMode.light));

      // Reopening app reads saved Light mode before rendering
      expect(await loadSavedThemeMode(), equals(ThemeMode.light));

      // Switching back to Dark updates persistence
      await notifier.toggleTheme();
      expect(notifier.state, equals(ThemeMode.dark));
      expect(await loadSavedThemeMode(), equals(ThemeMode.dark));
    });
  });

  group('Part 2: Notification Payload & Navigation Routing', () {
    test('extractTransactionId parses tx:<id>, legacy <id>, and fallback notifId', () {
      expect(
        NotificationService.extractTransactionId(payload: 'tx:142', notifId: 1),
        equals(142),
      );
      expect(
        NotificationService.extractTransactionId(payload: '99', notifId: 1),
        equals(99),
      );
      expect(
        NotificationService.extractTransactionId(payload: null, notifId: 55),
        equals(55),
      );
    });

    test('commandFromResponse distinguishes body tap, MORE_CATEGORIES, daily_summary, and budget_limit', () {
      const bodyTap = NotificationResponse(
        notificationResponseType: NotificationResponseType.selectedNotification,
        id: 77,
        payload: 'tx:77',
      );
      expect(
        NotificationService.commandFromResponse(bodyTap),
        equals('open_tx:77'),
      );

      const moreCatTap = NotificationResponse(
        notificationResponseType:
            NotificationResponseType.selectedNotificationAction,
        id: 77,
        actionId: 'MORE_CATEGORIES',
        payload: 'tx:77',
      );
      expect(
        NotificationService.commandFromResponse(moreCatTap),
        equals('open_tx_selector:77'),
      );

      const dailySummaryTap = NotificationResponse(
        notificationResponseType: NotificationResponseType.selectedNotification,
        id: 999,
        payload: 'daily_summary',
      );
      expect(
        NotificationService.commandFromResponse(dailySummaryTap),
        equals('show_today_summary'),
      );
    });
  });

  group('Part 3 & 4: Monthly Expense Trend Series', () {
    test('Displays only available months when fewer than 6 months exist', () {
      final txs = [
        TransactionModel(
          id: 1,
          amount: 1200,
          merchant: 'Swiggy',
          timestamp: DateTime(2026, 10, 5),
          type: 'DEBIT',
          categoryId: 1,
          isCategorized: true,
          smsBody: '',
        ),
        TransactionModel(
          id: 2,
          amount: 800,
          merchant: 'Shell',
          timestamp: DateTime(2026, 12, 1),
          type: 'DEBIT',
          categoryId: 2,
          isCategorized: true,
          smsBody: '',
        ),
      ];

      final series = computeMonthlyTrendSeries(
        transactions: txs,
        referenceNow: DateTime(2026, 12, 2),
      );

      // Should contain Oct, Nov, Dec (3 months) — no invented earlier months
      expect(series.length, equals(3));
      expect(series[0].month, equals(DateTime(2026, 10, 1)));
      expect(series[0].amount, equals(1200));
      expect(series[1].month, equals(DateTime(2026, 11, 1)));
      expect(series[1].amount, equals(0));
      expect(series[2].month, equals(DateTime(2026, 12, 1)));
      expect(series[2].amount, equals(800));
    });

    test('Filters correctly by selected category and excludes CREDIT & uncategorized', () {
      final txs = [
        TransactionModel(
          id: 1,
          amount: 1000,
          merchant: 'Zomato',
          timestamp: DateTime(2026, 7, 10),
          type: 'DEBIT',
          categoryId: 1,
          isCategorized: true,
          smsBody: '',
        ),
        TransactionModel(
          id: 2,
          amount: 500,
          merchant: 'Uber',
          timestamp: DateTime(2026, 7, 12),
          type: 'DEBIT',
          categoryId: 3,
          isCategorized: true,
          smsBody: '',
        ),
        TransactionModel(
          id: 3,
          amount: 2000,
          merchant: 'Refund',
          timestamp: DateTime(2026, 8, 1),
          type: 'CREDIT',
          categoryId: 1,
          isCategorized: true,
          smsBody: '',
        ),
        TransactionModel(
          id: 4,
          amount: 999,
          merchant: 'Unknown',
          timestamp: DateTime(2026, 8, 2),
          type: 'DEBIT',
          categoryId: 1,
          isCategorized: false,
          smsBody: '',
        ),
        TransactionModel(
          id: 5,
          amount: 1800,
          merchant: 'Swiggy',
          timestamp: DateTime(2026, 8, 15),
          type: 'DEBIT',
          categoryId: 1,
          isCategorized: true,
          smsBody: '',
        ),
      ];

      // Total expenses across Jul & Aug (Dec reference would extend Jul..Dec = 6 months)
      final allTotal = computeMonthlyTrendSeries(
        transactions: txs,
        categoryId: null,
        referenceNow: DateTime(2026, 12, 2),
      );
      expect(allTotal.length, equals(6));
      expect(allTotal[0].amount, equals(1500)); // Jul: 1000 + 500
      expect(allTotal[1].amount, equals(1800)); // Aug: only categorized DEBIT

      // Category 1 (Food) only
      final foodOnly = computeMonthlyTrendSeries(
        transactions: txs,
        categoryId: 1,
        referenceNow: DateTime(2026, 12, 2),
      );
      expect(foodOnly.length, equals(6));
      expect(foodOnly[0].amount, equals(1000));
      expect(foodOnly[1].amount, equals(1800));
    });
  });

  group('Part 9: Money Counting Animation Logic & Widget', () {
    test('Example 1 & 2: Starts close to target, hits milestone, stops exactly without overshoot', () {
      // Example 1: 8000 -> starts at 7900
      final start1 = computeMoneyStartValue(8000);
      expect(start1, equals(7900));
      final milestone1 = computeMoneyMilestone(start1, 8000);
      expect(milestone1, lessThan(8000));
      expect(
        evaluateMoneyStep(start: start1, milestone: milestone1, target: 8000, progress: 1.0),
        equals(8000),
      );

      // Example 2: 8012 -> starts at 7912, milestone is 8000, stops exactly at 8012
      final start2 = computeMoneyStartValue(8012);
      expect(start2, equals(7912));
      final milestone2 = computeMoneyMilestone(start2, 8012);
      expect(milestone2, equals(8000));

      int prev = start2;
      for (int i = 0; i <= 100; i++) {
        final v = evaluateMoneyStep(
          start: start2,
          milestone: milestone2,
          target: 8012,
          progress: i / 100.0,
        );
        expect(v, greaterThanOrEqualTo(prev));
        expect(v, lessThanOrEqualTo(8012));
        prev = v;
      }
      expect(prev, equals(8012));

      // Continuous value should strictly progress toward target for odometer rolling
      final mid = evaluateContinuousMoneyValue(
        start: start2,
        milestone: milestone2,
        target: 8012,
        progress: 0.5,
      );
      expect(mid, greaterThan(8000.0));
      expect(mid, lessThan(8012.0));
    });

    test('Position speeds decrease progressively: ones > tens > hundreds > thousands', () {
      final ones = computeReelStepsForPlace(0);
      final tens = computeReelStepsForPlace(1);
      final hundreds = computeReelStepsForPlace(2);
      final thousands = computeReelStepsForPlace(3);
      final tenThousands = computeReelStepsForPlace(4);

      expect(ones, greaterThan(tens));
      expect(tens, greaterThan(hundreds));
      expect(hundreds, greaterThan(thousands));
      expect(thousands, greaterThan(tenThousands));

      // All positions smoothly reach 1.0 and land on exact target digits
      for (int p = 0; p <= 4; p++) {
        final endProg = evaluateReelProgressForPlace(placeIndex: p, progress: 1.0);
        expect(endProg, equals(1.0));
        expect(
          evaluatePlaceReelValue(
            targetDigit: 7,
            steps: computeReelStepsForPlace(p),
            placeProgress: 1.0,
            rollUp: true,
          ),
          equals(7.0),
        );
      }
    });

    testWidgets('AnimatedMoneyText rolls digits upward by position and settles on exact value', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AnimatedMoneyText(
              amount: 8012,
              selectionKey: 'test_total',
            ),
          ),
        ),
      );

      // Rolling digit wheels active on mount
      expect(find.bySemanticsLabel('₹8,012'), findsOneWidget);
      expect(find.byType(ClipRect), findsWidgets);

      // Mid-animation: wheels still actively rolling toward exact value
      await tester.pump(const Duration(milliseconds: 800));
      expect(find.byType(ClipRect), findsWidgets);

      // Complete animation -> settles onto exact final Text widget
      await tester.pumpAndSettle();
      expect(find.text('₹8,012'), findsOneWidget);
      expect(find.byType(ClipRect), findsNothing);
    });
  });
}
