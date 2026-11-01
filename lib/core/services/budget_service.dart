import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:sqflite/sqflite.dart';
import '../../data/database/database_helper.dart';
import '../../data/models/category_model.dart';

class BudgetService {
  static final BudgetService _instance = BudgetService._internal();
  factory BudgetService() => _instance;
  BudgetService._internal();

  final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  static const String channelId = 'budget_limits_channel';
  static const String channelName = 'Budget Limits & Alerts';
  static const String channelDescription =
      'Notifications when category spending limits are reached or exceeded';

  static int getNotificationId(int categoryId) => 20000 + categoryId;

  String formatCurrency(num amount) {
    try {
      final formatter = NumberFormat.currency(
        symbol: '₹',
        decimalDigits: amount % 1 == 0 ? 0 : 2,
        locale: 'en_IN',
      );
      return formatter.format(amount);
    } catch (_) {
      return '₹${amount.toStringAsFixed(amount % 1 == 0 ? 0 : 2)}';
    }
  }

  /// Calculates the total categorized DEBIT expenses for a given category in the specified month.
  Future<double> getCategoryMonthlySpending(
    int categoryId, {
    DateTime? targetDate,
    Database? db,
  }) async {
    final now = targetDate ?? DateTime.now();
    final startOfMonth = DateTime(now.year, now.month, 1, 0, 0, 0);
    final endOfMonth = DateTime(now.year, now.month + 1, 0, 23, 59, 59);

    final dbHelper = DatabaseHelper();
    return await dbHelper.getCategoryMonthlySpending(
      categoryId,
      startOfMonth,
      endOfMonth,
      db: db,
    );
  }

  /// Calculates spending for all categories for the current month.
  Future<Map<int, double>> getAllCategoriesMonthlySpending({
    DateTime? targetDate,
    Database? db,
  }) async {
    final now = targetDate ?? DateTime.now();
    final startOfMonth = DateTime(now.year, now.month, 1, 0, 0, 0);
    final endOfMonth = DateTime(now.year, now.month + 1, 0, 23, 59, 59);

    final targetDb = db ?? await DatabaseHelper().database;
    final result = await targetDb.rawQuery('''
      SELECT category_id, SUM(amount) as total FROM transactions
      WHERE type = 'DEBIT'
        AND is_categorized = 1
        AND timestamp >= ?
        AND timestamp <= ?
      GROUP BY category_id
    ''', [
      startOfMonth.toIso8601String(),
      endOfMonth.toIso8601String(),
    ]);

    final Map<int, double> spending = {};
    for (var row in result) {
      final catId = row['category_id'] as int?;
      final total = (row['total'] as num?)?.toDouble() ?? 0.0;
      if (catId != null) {
        spending[catId] = total;
      }
    }
    return spending;
  }

  /// Checks the budget limit for a specific category and evaluates all notification scenarios:
  /// - Scenario A: Budget reached (spent == limit)
  /// - Scenario B: Budget exceeded (spent > limit)
  /// - Scenario C: Already exceeded, additional expense arrives (updates existing notification)
  /// - Scenario D: Spending falls below limit (resets alert state and cancels notification)
  /// - Scenario E: New month (starts fresh, resets alert state for new month)
  /// - Scenario F: Limit changed (recalculates immediately and updates notification status)
  Future<void> checkBudgetLimit(int categoryId, {Database? db}) async {
    try {
      final dbHelper = DatabaseHelper();
      final targetDb = db ?? await dbHelper.database;

      final category = await dbHelper.getCategoryById(categoryId);
      if (category == null) return;

      final int notifId = getNotificationId(categoryId);

      // If budget is not enabled or no valid limit, ensure any alert is cleared
      if (!category.budgetEnabled || category.monthlyLimit == null || category.monthlyLimit! <= 0) {
        if (category.budgetAlertState != 'NONE') {
          await dbHelper.updateCategoryBudgetAlert(
            categoryId,
            state: 'NONE',
            month: null,
            db: targetDb,
          );
        }
        await _notificationsPlugin.cancel(notifId);
        return;
      }

      final now = DateTime.now();
      final currentMonthKey =
          "${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}";

      // Scenario E: If month has rolled over, treat previous alert state as NONE for the new month
      final bool isCurrentMonth = category.budgetAlertMonth == currentMonthKey;
      final String previousState = isCurrentMonth ? category.budgetAlertState : 'NONE';

      final double spent = await getCategoryMonthlySpending(categoryId, targetDate: now, db: targetDb);
      final double limit = category.monthlyLimit!;

      if (spent < limit) {
        // Scenario D: Spending is below the limit.
        // If an alert was previously active, reset the alert state and dismiss notification.
        if (previousState != 'NONE') {
          await dbHelper.updateCategoryBudgetAlert(
            categoryId,
            state: 'NONE',
            month: currentMonthKey,
            db: targetDb,
          );
          await _notificationsPlugin.cancel(notifId);
        }
      } else if (spent == limit) {
        // Scenario A: Budget limit reached exactly (100%)
        if (previousState != 'REACHED') {
          await _showBudgetReachedNotification(
            category: category,
            spent: spent,
            limit: limit,
          );
          await dbHelper.updateCategoryBudgetAlert(
            categoryId,
            state: 'REACHED',
            month: currentMonthKey,
            db: targetDb,
          );
        }
      } else {
        // spent > limit
        // Scenario B: Budget exceeded for the first time
        // Scenario C: Already exceeded, update existing notification with latest amount
        final bool isAlreadyExceeded = previousState == 'EXCEEDED';

        await _showBudgetExceededNotification(
          category: category,
          spent: spent,
          limit: limit,
          isUpdate: isAlreadyExceeded,
        );

        if (!isAlreadyExceeded || category.budgetAlertMonth != currentMonthKey) {
          await dbHelper.updateCategoryBudgetAlert(
            categoryId,
            state: 'EXCEEDED',
            month: currentMonthKey,
            db: targetDb,
          );
        }
      }
    } catch (e, stack) {
      debugPrint('Error in checkBudgetLimit for category $categoryId: $e\n$stack');
    }
  }

  /// Checks budget limits for all categories.
  Future<void> checkAllBudgetLimits({Database? db}) async {
    final dbHelper = DatabaseHelper();
    final categories = await dbHelper.getCategories();
    for (var cat in categories) {
      if (cat.id != null && cat.hasBudget) {
        await checkBudgetLimit(cat.id!, db: db);
      }
    }
  }

  Future<void> _showBudgetReachedNotification({
    required CategoryModel category,
    required double spent,
    required double limit,
  }) async {
    final int notifId = getNotificationId(category.id!);
    final String formattedSpent = formatCurrency(spent);
    final String formattedLimit = formatCurrency(limit);

    final title = 'Budget Limit Reached!';
    final body =
        '${category.icon} ${category.name} budget has been reached.\n$formattedSpent / $formattedLimit\nYou have used 100% of your monthly ${category.name} budget.';

    final AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
      channelId,
      channelName,
      channelDescription: channelDescription,
      importance: Importance.max,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      color: const Color(0xFFE53935), // Red Warning Accent
      ticker: 'Budget Limit Reached',
      styleInformation: BigTextStyleInformation(
        '<font color="#D32F2F"><b>${category.icon} ${category.name}</b> budget has been reached.</font><br><br>'
        '<b>$formattedSpent / $formattedLimit</b><br>'
        'You have used 100% of your monthly ${category.name} budget.',
        htmlFormatBigText: true,
        contentTitle: '<b>⚠️ Budget Limit Reached!</b>',
        htmlFormatContentTitle: true,
        summaryText: '🚨 Budget Alert',
        htmlFormatSummaryText: true,
      ),
    );

    final NotificationDetails platformDetails =
        NotificationDetails(android: androidDetails);

    await _notificationsPlugin.show(
      notifId,
      title,
      body,
      platformDetails,
      payload: 'budget_limit:${category.id}',
    );
  }

  Future<void> _showBudgetExceededNotification({
    required CategoryModel category,
    required double spent,
    required double limit,
    required bool isUpdate,
  }) async {
    final int notifId = getNotificationId(category.id!);
    final double exceededBy = spent - limit;

    final String formattedSpent = formatCurrency(spent);
    final String formattedLimit = formatCurrency(limit);
    final String formattedExceeded = formatCurrency(exceededBy);

    final title = '${category.icon} ${category.name} Budget Exceeded!';
    final body =
        'Your ${category.name} spending has exceeded its monthly budget.\nSpent: $formattedSpent\nBudget: $formattedLimit\nExceeded by: $formattedExceeded';

    final AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
      channelId,
      channelName,
      channelDescription: channelDescription,
      importance: Importance.max,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      color: const Color(0xFFD32F2F), // Red Warning Style
      onlyAlertOnce: isUpdate, // Scenario C: update existing notification without repeated alert chime
      ticker: 'Budget Exceeded',
      styleInformation: BigTextStyleInformation(
        '<font color="#D32F2F">Your <b>${category.icon} ${category.name}</b> spending has exceeded its monthly budget.</font><br><br>'
        'Spent: <b>$formattedSpent</b><br>'
        'Budget: <b>$formattedLimit</b><br>'
        '<font color="#D32F2F"><b>Exceeded by: $formattedExceeded</b></font>',
        htmlFormatBigText: true,
        contentTitle: '<b>🚨 ${category.icon} ${category.name} Budget Exceeded!</b>',
        htmlFormatContentTitle: true,
        summaryText: '⚠️ Over Budget',
        htmlFormatSummaryText: true,
      ),
    );

    final NotificationDetails platformDetails =
        NotificationDetails(android: androidDetails);

    await _notificationsPlugin.show(
      notifId,
      title,
      body,
      platformDetails,
      payload: 'budget_limit:${category.id}',
    );
  }

  Future<void> cancelNotification(int categoryId) async {
    await _notificationsPlugin.cancel(getNotificationId(categoryId));
  }
}
