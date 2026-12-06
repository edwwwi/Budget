import 'dart:isolate';
import 'dart:ui';
import 'package:another_telephony/telephony.dart';
import 'package:flutter/foundation.dart';
import '../core/services/budget_service.dart';
import '../core/services/notification_service.dart';
import '../data/database/database_helper.dart';
import 'sms_parser.dart';

// Top-level function for background handling msg
@pragma('vm:entry-point')
void backgroundMessageHandler(SmsMessage message) async {
  debugPrint("Background SMS received from ${message.address}: ${message.body}");
  await _processSms(message);
}

Future<void> _processSms(SmsMessage message) async {
  try {
    await NotificationService().init(checkLaunchDetails: false);
  } catch (e) {
    debugPrint("Failed to init notifications in background: $e");
  }

  final dbHelper = DatabaseHelper();
  final categories = await dbHelper.getCategories();

  final transaction = SmsParser.parse(
    message.body,
    message.date,
    availableCategories: categories,
  );

  if (transaction != null) {
    final existing = await dbHelper.getInstanceBySmsHash(transaction.smsHash!);

    if (existing == null) {
      final int id = await dbHelper.insertTransaction(transaction);

      // Notify main UI isolate immediately if app is open in memory
      final SendPort? sendPort =
          IsolateNameServer.lookupPortByName('budgify_refresh');
      if (sendPort != null) {
        sendPort.send('refresh');
      }

      // Trigger Notification for categorization / details
      await NotificationService.showNotification(
        id: id,
        amount: transaction.amount,
        merchant: transaction.merchant,
      );

      // If auto-categorized, evaluate category budget limit immediately
      if (transaction.isCategorized && transaction.type == 'DEBIT') {
        await BudgetService().checkBudgetLimit(transaction.categoryId);
      }
    }
  }
}

class SmsListenerService {
  final Telephony telephony = Telephony.instance;

  void init() {
    telephony.listenIncomingSms(
      onNewMessage: (SmsMessage message) {
        debugPrint("Foreground SMS received from ${message.address}: ${message.body}");
        _processSms(message);
      },
      onBackgroundMessage: backgroundMessageHandler,
    );
  }
}
