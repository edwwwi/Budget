import 'dart:async';
import 'dart:isolate';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../../data/database/database_helper.dart';
import 'budget_service.dart';

@pragma('vm:entry-point')
void notificationTapBackground(NotificationResponse notificationResponse) {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();

  final actionId = notificationResponse.actionId;
  final payload = notificationResponse.payload;

  if (actionId == 'MORE_CATEGORIES') {
    final int? txId = NotificationService.extractTransactionId(
      payload: payload,
      notifId: notificationResponse.id,
    );
    if (txId != null) {
      NotificationService.dispatchNavigationCommand('open_tx_selector:$txId');
    }
    return;
  }

  if (actionId != null && actionId.isNotEmpty) {
    NotificationService.handleAction(
      notificationResponse.id,
      actionId,
      payload,
      notificationResponse.input,
    );
    return;
  }

  final cmd = NotificationService.commandFromResponse(notificationResponse);
  if (cmd != null) {
    NotificationService.dispatchNavigationCommand(cmd);
  }
}

class NotificationService {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin =
      FlutterLocalNotificationsPlugin();

  static String? _pendingNavigationCommand;
  static final StreamController<String> _navigationController =
      StreamController<String>.broadcast();

  static Stream<String> get navigationStream => _navigationController.stream;

  static String? consumePendingNavigationCommand() {
    final cmd = _pendingNavigationCommand;
    _pendingNavigationCommand = null;
    return cmd;
  }

  static void dispatchNavigationCommand(String command) {
    _pendingNavigationCommand = command;
    if (_navigationController.hasListener) {
      _navigationController.add(command);
    }
    final SendPort? sendPort =
        IsolateNameServer.lookupPortByName('budgify_refresh');
    if (sendPort != null) {
      sendPort.send(command);
    }
  }

  static int? extractTransactionId({String? payload, int? notifId}) {
    if (payload != null && payload.isNotEmpty) {
      if (payload.startsWith('tx:')) {
        final parsed = int.tryParse(payload.substring(3));
        if (parsed != null) return parsed;
      }
      final parsedPlain = int.tryParse(payload);
      if (parsedPlain != null) return parsedPlain;
    }
    return notifId;
  }

  static String? commandFromResponse(NotificationResponse response) {
    final payload = response.payload;
    if (payload == 'daily_summary') {
      return 'show_today_summary';
    }
    if (payload != null && payload.startsWith('budget_limit:')) {
      return payload;
    }
    final txId = extractTransactionId(payload: payload, notifId: response.id);
    if (txId != null) {
      if (response.actionId == 'MORE_CATEGORIES') {
        return 'open_tx_selector:$txId';
      }
      return 'open_tx:$txId';
    }
    return null;
  }

  Future<void> init({bool checkLaunchDetails = true}) async {
    const AndroidInitializationSettings initializationSettingsAndroid =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const InitializationSettings initializationSettings =
        InitializationSettings(
      android: initializationSettingsAndroid,
    );

    await flutterLocalNotificationsPlugin.initialize(
      initializationSettings,
      onDidReceiveNotificationResponse: onDidReceiveNotificationResponse,
      onDidReceiveBackgroundNotificationResponse: notificationTapBackground,
    );

    final androidImplementation = flutterLocalNotificationsPlugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    if (androidImplementation != null) {
      await androidImplementation.createNotificationChannel(
        const AndroidNotificationChannel(
          'budgify_channel_id',
          'Budify Transactions',
          description: 'Notifications for detected transactions',
          importance: Importance.max,
        ),
      );
      await androidImplementation.createNotificationChannel(
        const AndroidNotificationChannel(
          'daily_summary_id',
          'Daily Summary',
          description: 'Daily expense summary at 11 PM',
          importance: Importance.max,
        ),
      );
      await androidImplementation.createNotificationChannel(
        const AndroidNotificationChannel(
          BudgetService.channelId,
          BudgetService.channelName,
          description: BudgetService.channelDescription,
          importance: Importance.max,
        ),
      );
    }

    if (checkLaunchDetails) {
      final launchDetails =
          await flutterLocalNotificationsPlugin.getNotificationAppLaunchDetails();
      if (launchDetails != null &&
          launchDetails.didNotificationLaunchApp &&
          launchDetails.notificationResponse != null) {
        final response = launchDetails.notificationResponse!;
        final actionId = response.actionId;
        if (actionId == null ||
            actionId.isEmpty ||
            actionId == 'MORE_CATEGORIES') {
          final cmd = commandFromResponse(response);
          if (cmd != null) {
            _pendingNavigationCommand = cmd;
          }
        }
      }
    }
  }

  Future<void> cancelNotification(int id) async {
    try {
      await flutterLocalNotificationsPlugin.cancel(id);
    } catch (e) {
      debugPrint('Error cancelling notification $id: $e');
    }
  }

  static Future<void> showNotification({
    required int id,
    required double amount,
    required String merchant,
  }) async {
    final FlutterLocalNotificationsPlugin flnp =
        FlutterLocalNotificationsPlugin();

    final amountString = '₹${amount.toStringAsFixed(0)}';

    final dbHelper = DatabaseHelper();
    final db = await dbHelper.database;

    // Fetch up to 3 quick-category actions dynamically from SQLite
    // (favorites first, then other user/database categories — never hardcoded).
    final List<Map<String, dynamic>> catMaps = await db.query(
      'categories',
      orderBy: 'is_favorite DESC, id ASC',
      limit: 3,
    );

    final List<AndroidNotificationAction> actions = [];
    for (var cat in catMaps) {
      actions.add(
        AndroidNotificationAction(
          cat['id'].toString(),
          '${cat['icon']} ${cat['name']}',
          cancelNotification: false,
        ),
      );
    }

    // Also include a route to open the full in-app category selector when supported.
    actions.add(
      const AndroidNotificationAction(
        'MORE_CATEGORIES',
        'More Categories',
        showsUserInterface: true,
        cancelNotification: true,
      ),
    );

    final AndroidNotificationDetails androidPlatformChannelSpecifics =
        AndroidNotificationDetails(
      'budgify_channel_id',
      'Budify Transactions',
      channelDescription: 'Notifications for detected transactions',
      importance: Importance.max,
      priority: Priority.high,
      ticker: 'Expense Detected',
      icon: '@mipmap/ic_launcher',
      color: const Color(0xFF6C63FF), // Primary Brand Color
      styleInformation: BigTextStyleInformation(
        '<br><b>Select Category</b><br><small>Tap notification for all categories & details</small>',
        htmlFormatBigText: true,
        contentTitle: '<b>$amountString</b><br><small>$merchant</small>',
        htmlFormatContentTitle: true,
        summaryText: '💸 Expense Detected',
        htmlFormatSummaryText: true,
      ),
      actions: actions,
    );
    final NotificationDetails platformChannelSpecifics =
        NotificationDetails(android: androidPlatformChannelSpecifics);

    await flnp.show(
      id,
      'Expense Detected',
      '$merchant: $amountString',
      platformChannelSpecifics,
      payload: 'tx:$id',
    );
  }

  static Future<void> showSuccessNotification({
    required int id,
    required String amountString,
    required String merchant,
    required String category,
  }) async {
    final FlutterLocalNotificationsPlugin flnp =
        FlutterLocalNotificationsPlugin();

    final AndroidNotificationDetails androidPlatformChannelSpecifics =
        AndroidNotificationDetails(
      'budgify_channel_id',
      'Budify Transactions',
      channelDescription: 'Notifications for detected transactions',
      importance: Importance.max,
      priority: Priority.high,
      icon: '@mipmap/ic_launcher',
      color: const Color(0xFF4CAF50), // Green Accent for success
      styleInformation: BigTextStyleInformation(
        '<br>Category:<br><b>$category</b><br><br>Saved Successfully',
        htmlFormatBigText: true,
        contentTitle: '<b>$amountString</b><br><small>$merchant</small>',
        htmlFormatContentTitle: true,
        summaryText: '✓ Expense Categorized',
        htmlFormatSummaryText: true,
      ),
    );
    final NotificationDetails platformChannelSpecifics =
        NotificationDetails(android: androidPlatformChannelSpecifics);

    await flnp.show(
      id,
      '✓ Expense Categorized',
      'Saved Successfully',
      platformChannelSpecifics,
    );

    // Auto dismiss after 1 second
    Future.delayed(const Duration(seconds: 1), () {
      flnp.cancel(id);
    });
  }

  static void onDidReceiveNotificationResponse(
      NotificationResponse notificationResponse) async {
    final actionId = notificationResponse.actionId;

    if (actionId == 'MORE_CATEGORIES') {
      final txId = extractTransactionId(
        payload: notificationResponse.payload,
        notifId: notificationResponse.id,
      );
      if (txId != null) {
        dispatchNavigationCommand('open_tx_selector:$txId');
      }
      return;
    }

    if (actionId != null && actionId.isNotEmpty) {
      handleAction(
        notificationResponse.id,
        actionId,
        notificationResponse.payload,
        notificationResponse.input,
      );
      return;
    }

    // Body tap (no action button clicked): navigate inside app
    final cmd = commandFromResponse(notificationResponse);
    if (cmd != null) {
      dispatchNavigationCommand(cmd);
    }
  }

  static void handleAction(
      int? notifId, String actionId, String? payload, String? input) async {
    final int? transactionId =
        extractTransactionId(payload: payload, notifId: notifId);

    if (transactionId == null) {
      debugPrint(
          "ERROR: transactionId is null in handleAction. Payload: $payload");
      return;
    }

    final dbHelper = DatabaseHelper();
    final FlutterLocalNotificationsPlugin flnp =
        FlutterLocalNotificationsPlugin();

    try {
      final db = await dbHelper.database;
      bool success = false;
      String categoryIcon = '';

      if (actionId == 'ADD_NOTE') {
        if (input != null && input.isNotEmpty) {
          await db.update(
            'transactions',
            {'note': input},
            where: 'id = ?',
            whereArgs: [transactionId],
          );
          success = true;
        }
      } else {
        final int? catId = int.tryParse(actionId);
        if (catId != null) {
          final List<Map<String, dynamic>> catMap = await db.query(
            'categories',
            where: 'id = ?',
            whereArgs: [catId],
          );
          if (catMap.isNotEmpty) {
            categoryIcon = '${catMap.first['icon']} ${catMap.first['name']}';
          }

          int updated = await db.update(
            'transactions',
            {'category_id': catId, 'is_categorized': 1},
            where: 'id = ?',
            whereArgs: [transactionId],
          );
          if (updated > 0) {
            success = true;
            // Check category budget limit after transaction categorization
            await BudgetService().checkBudgetLimit(catId, db: db);
          } else {
            debugPrint(
                "WARNING: DB update returned 0 rows affected for ID $transactionId");
          }
        }
      }

      if (success) {
        // Notify main isolate to refresh Riverpod IMMEDIATELY so the UI reflects the change
        final SendPort? sendPort =
            IsolateNameServer.lookupPortByName('budgify_refresh');
        if (sendPort != null) {
          sendPort.send('refresh');
        } else {
          debugPrint("WARNING: budgify_refresh port not found!");
        }

        // Fetch transaction to display correct values in success notification
        final List<Map<String, dynamic>> maps = await db.query(
          'transactions',
          where: 'id = ?',
          whereArgs: [transactionId],
        );

        if (maps.isNotEmpty && actionId != 'ADD_NOTE') {
          final double amount = (maps.first['amount'] as num).toDouble();
          final String merchant = maps.first['merchant'] as String;

          await showSuccessNotification(
            id: transactionId,
            amountString: '₹${amount.toStringAsFixed(0)}',
            merchant: merchant,
            category: categoryIcon,
          );
        } else {
          await flnp.cancel(transactionId);
        }
      } else {
        await flnp.cancel(transactionId);
      }
    } catch (e) {
      debugPrint('Error updating transaction from notification: $e');
      await flnp.cancel(transactionId);
    }
  }
}
