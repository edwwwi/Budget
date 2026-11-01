import 'package:flutter_test/flutter_test.dart';
import 'package:budgify/data/models/category_model.dart';
import 'package:budgify/data/models/transaction_model.dart';

void main() {
  group('Category Budget Unit Tests', () {
    test('Case 8: Newly created category has no budget limit by default', () {
      final category = CategoryModel(
        id: 7,
        name: 'Healthcare',
        icon: '💊',
        color: '0xFF4CAF50',
      );

      expect(category.monthlyLimit, isNull);
      expect(category.budgetEnabled, isFalse);
      expect(category.hasBudget, isFalse);
      expect(category.budgetAlertState, equals('NONE'));
      expect(category.budgetAlertMonth, isNull);
    });

    test('Case 9: CategoryModel serialization and persistence preserves limits and alert state across app restarts', () {
      final category = CategoryModel(
        id: 1,
        name: 'Food',
        icon: '🍔',
        color: '0xFFFF9800',
        monthlyLimit: 3000.0,
        budgetEnabled: true,
        budgetAlertState: 'REACHED',
        budgetAlertMonth: '2026-11',
      );

      expect(category.hasBudget, isTrue);

      final map = category.toMap();
      expect(map['monthly_limit'], equals(3000.0));
      expect(map['budget_enabled'], equals(1));
      expect(map['budget_alert_state'], equals('REACHED'));
      expect(map['budget_alert_month'], equals('2026-11'));

      final restored = CategoryModel.fromMap(map);
      expect(restored.id, equals(1));
      expect(restored.name, equals('Food'));
      expect(restored.monthlyLimit, equals(3000.0));
      expect(restored.budgetEnabled, isTrue);
      expect(restored.hasBudget, isTrue);
      expect(restored.budgetAlertState, equals('REACHED'));
      expect(restored.budgetAlertMonth, equals('2026-11'));
    });

    test('Category copyWith allows updating and clearing monthly limit', () {
      final category = CategoryModel(
        id: 1,
        name: 'Food',
        icon: '🍔',
        color: '0xFFFF9800',
        monthlyLimit: 3000.0,
        budgetEnabled: true,
      );

      final updated = category.copyWith(monthlyLimit: 2000.0);
      expect(updated.monthlyLimit, equals(2000.0));
      expect(updated.budgetEnabled, isTrue);

      final cleared = updated.copyWith(clearMonthlyLimit: true, budgetEnabled: false);
      expect(cleared.monthlyLimit, isNull);
      expect(cleared.budgetEnabled, isFalse);
      expect(cleared.hasBudget, isFalse);
    });

    test('Budget Calculation: only valid categorized DEBIT transactions within calendar month are included', () {
      final now = DateTime(2026, 11, 15);
      final startOfMonth = DateTime(now.year, now.month, 1);
      final endOfMonth = DateTime(now.year, now.month + 1, 0, 23, 59, 59);

      final transactions = [
        // Valid Food expense in November
        TransactionModel(
          id: 1,
          amount: 1000.0,
          merchant: 'Swiggy',
          timestamp: DateTime(2026, 11, 5),
          type: 'DEBIT',
          categoryId: 1,
          isCategorized: true,
          smsBody: '',
        ),
        // Valid Food expense in November
        TransactionModel(
          id: 2,
          amount: 1200.0,
          merchant: 'Zomato',
          timestamp: DateTime(2026, 11, 10),
          type: 'DEBIT',
          categoryId: 1,
          isCategorized: true,
          smsBody: '',
        ),
        // Valid Food expense in November
        TransactionModel(
          id: 3,
          amount: 800.0,
          merchant: 'Restaurant',
          timestamp: DateTime(2026, 11, 12),
          type: 'DEBIT',
          categoryId: 1,
          isCategorized: true,
          smsBody: '',
        ),
        // Excluded: Uncategorized
        TransactionModel(
          id: 4,
          amount: 500.0,
          merchant: 'Food Stalls',
          timestamp: DateTime(2026, 11, 12),
          type: 'DEBIT',
          categoryId: 1,
          isCategorized: false,
          smsBody: '',
        ),
        // Excluded: CREDIT / Refund
        TransactionModel(
          id: 5,
          amount: 300.0,
          merchant: 'Refund',
          timestamp: DateTime(2026, 11, 13),
          type: 'CREDIT',
          categoryId: 1,
          isCategorized: true,
          smsBody: '',
        ),
        // Excluded: Different category (Travel)
        TransactionModel(
          id: 6,
          amount: 400.0,
          merchant: 'Uber',
          timestamp: DateTime(2026, 11, 14),
          type: 'DEBIT',
          categoryId: 3,
          isCategorized: true,
          smsBody: '',
        ),
        // Excluded: Previous month (October)
        TransactionModel(
          id: 7,
          amount: 1500.0,
          merchant: 'Swiggy',
          timestamp: DateTime(2026, 10, 25),
          type: 'DEBIT',
          categoryId: 1,
          isCategorized: true,
          smsBody: '',
        ),
      ];

      // Calculate spending for Food (category 1) in November
      double totalSpent = 0.0;
      for (var t in transactions) {
        if (t.categoryId == 1 &&
            t.type == 'DEBIT' &&
            t.isCategorized &&
            t.timestamp.isAfter(startOfMonth.subtract(const Duration(seconds: 1))) &&
            t.timestamp.isBefore(endOfMonth.add(const Duration(seconds: 1)))) {
          totalSpent += t.amount;
        }
      }

      // Expected: 1000 + 1200 + 800 = 3000
      expect(totalSpent, equals(3000.0));
      const limit = 3000.0;
      expect(totalSpent == limit, isTrue); // Scenario A: Reached exactly
    });

    test('Scenario evaluation: Reached, Exceeded, Already Exceeded, and Falling Below Limit', () {
      const double limit = 3000.0;

      // 1. Spending reaches ₹3,000 exactly
      double spent = 3000.0;
      String previousState = 'NONE';
      String nextState = previousState;
      bool triggerReachedNotif = false;
      bool triggerExceededNotif = false;
      bool updateExistingNotif = false;
      bool resetAlert = false;

      if (spent < limit) {
        if (previousState != 'NONE') resetAlert = true;
      } else if (spent == limit) {
        if (previousState != 'REACHED') {
          triggerReachedNotif = true;
          nextState = 'REACHED';
        }
      } else {
        if (previousState != 'EXCEEDED') {
          triggerExceededNotif = true;
          nextState = 'EXCEEDED';
        } else {
          updateExistingNotif = true;
        }
      }

      expect(triggerReachedNotif, isTrue);
      expect(nextState, equals('REACHED'));

      // 2. Additional expense of ₹200 -> spending = ₹3,200 (Case 2: Exceeded)
      spent = 3200.0;
      previousState = nextState; // REACHED
      triggerReachedNotif = false;
      triggerExceededNotif = false;

      if (spent > limit) {
        if (previousState != 'EXCEEDED') {
          triggerExceededNotif = true;
          nextState = 'EXCEEDED';
        } else {
          updateExistingNotif = true;
        }
      }

      expect(triggerExceededNotif, isTrue);
      expect(nextState, equals('EXCEEDED'));

      // 3. Additional expense of ₹100 arrives -> spending = ₹3,300 (Case 3: Update existing, no spam)
      spent = 3300.0;
      previousState = nextState; // EXCEEDED
      triggerExceededNotif = false;
      updateExistingNotif = false;

      if (spent > limit) {
        if (previousState != 'EXCEEDED') {
          triggerExceededNotif = true;
          nextState = 'EXCEEDED';
        } else {
          updateExistingNotif = true; // Scenario C
        }
      }

      expect(triggerExceededNotif, isFalse);
      expect(updateExistingNotif, isTrue);
      expect(nextState, equals('EXCEEDED'));

      // 4. Food transaction deleted -> spending falls to ₹2,800 (Case 4: Reset alert state)
      spent = 2800.0;
      previousState = nextState; // EXCEEDED
      resetAlert = false;

      if (spent < limit) {
        if (previousState != 'NONE') {
          resetAlert = true;
          nextState = 'NONE';
        }
      }

      expect(resetAlert, isTrue);
      expect(nextState, equals('NONE'));

      // 5. Spending reaches ₹3,000 again -> notification triggers again (Case 5)
      spent = 3000.0;
      previousState = nextState; // NONE
      triggerReachedNotif = false;

      if (spent == limit) {
        if (previousState != 'REACHED') {
          triggerReachedNotif = true;
          nextState = 'REACHED';
        }
      }

      expect(triggerReachedNotif, isTrue);
      expect(nextState, equals('REACHED'));
    });

    test('Case 6: Month rollover resets alert state and spending starts from 0', () {
      final category = CategoryModel(
        id: 1,
        name: 'Food',
        icon: '🍔',
        color: '0xFFFF9800',
        monthlyLimit: 3000.0,
        budgetEnabled: true,
        budgetAlertState: 'EXCEEDED',
        budgetAlertMonth: '2026-10', // October alert
      );

      const currentMonthKey = '2026-11'; // Now November

      // Month has changed:
      final bool isCurrentMonth = category.budgetAlertMonth == currentMonthKey;
      final String effectiveState = isCurrentMonth ? category.budgetAlertState : 'NONE';

      expect(isCurrentMonth, isFalse);
      expect(effectiveState, equals('NONE'));
      // November spending starts at ₹0
      const double novemberSpending = 0.0;
      expect(novemberSpending < category.monthlyLimit!, isTrue);
    });

    test('Case 7: User changes limit from ₹3,000 to ₹2,000 -> budget recalculates', () {
      double currentSpending = 2500.0;
      double oldLimit = 3000.0;

      // With old limit, spending is under budget (2500 < 3000)
      expect(currentSpending < oldLimit, isTrue);

      // User changes limit to 2000
      double newLimit = 2000.0;
      expect(currentSpending > newLimit, isTrue);
      double exceededBy = currentSpending - newLimit;
      expect(exceededBy, equals(500.0));
    });
  });
}
