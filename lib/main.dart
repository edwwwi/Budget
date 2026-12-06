import 'dart:async';
import 'dart:isolate';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:workmanager/workmanager.dart';
import 'package:android_alarm_manager_plus/android_alarm_manager_plus.dart';
import 'background/daily_summary_worker.dart';
import 'background/sms_listener_service.dart';
import 'core/constants.dart';
import 'core/services/monthly_csv_backup_service.dart';
import 'core/services/notification_service.dart';
import 'core/theme.dart';
import 'features/home/main_page.dart';
import 'providers/categories_provider.dart';
import 'providers/navigation_provider.dart';
import 'providers/transaction_provider.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

void _scheduleDailySummary() {
  final now = DateTime.now();
  var target = DateTime(now.year, now.month, now.day, 23, 0);
  if (now.isAfter(target)) {
    target = target.add(const Duration(days: 1));
  }

  // Guarantee execution exactly at 11:00 PM via Alarm Manager
  AndroidAlarmManager.periodic(
    const Duration(days: 1),
    999, // Alarm ID
    alarmDailySummaryHandler,
    startAt: target,
    exact: true,
    wakeup: true,
    rescheduleOnReboot: true,
  );

  // Keep workmanager as a fallback for older devices or restricted environments
  final initialDelay = target.difference(now);
  Workmanager().registerPeriodicTask(
    "daily_summary_task",
    "dailySummary",
    frequency: const Duration(days: 1),
    initialDelay: initialDelay,
  );
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Load persisted theme BEFORE rendering any UI to prevent theme flicker.
  final savedThemeMode = await loadSavedThemeMode();

  // Initialize Services
  await NotificationService().init(checkLaunchDetails: true);
  SmsListenerService().init();

  Workmanager().initialize(
    callbackDispatcher,
  );

  await AndroidAlarmManager.initialize();

  _scheduleDailySummary();

  runApp(
    ProviderScope(
      overrides: [
        initialThemeModeProvider.overrideWithValue(savedThemeMode),
      ],
      child: const BudifyApp(),
    ),
  );
}

class BudifyApp extends ConsumerStatefulWidget {
  const BudifyApp({super.key});

  @override
  ConsumerState<BudifyApp> createState() => _BudifyAppState();
}

class _BudifyAppState extends ConsumerState<BudifyApp>
    with WidgetsBindingObserver {
  final ReceivePort _port = ReceivePort();
  StreamSubscription<String>? _navSub;
  int _highlightNonce = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _requestPermissions();

    // Register port for background isolate communication
    IsolateNameServer.removePortNameMapping('budgify_refresh');
    IsolateNameServer.registerPortWithName(_port.sendPort, 'budgify_refresh');
    _port.listen((dynamic data) {
      if (data is String) {
        _handleCommand(data);
      }
    });

    // Listen to live notification navigation commands in the main isolate
    _navSub = NotificationService.navigationStream.listen(_handleCommand);

    // Handle cold-start notification launch & automatic monthly CSV backup after mount
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final pending = NotificationService.consumePendingNavigationCommand();
      if (pending != null) {
        _handleCommand(pending);
      }
      MonthlyCsvBackupService().runMonthlyBackupIfNeeded(allowPublicExport: true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      MonthlyCsvBackupService().runMonthlyBackupIfNeeded(allowPublicExport: true);
    }
  }

  void _handleCommand(String command) {
    if (!mounted) return;

    if (command == 'refresh') {
      ref.read(transactionListProvider.notifier).refresh();
      ref.read(categoriesProvider.notifier).refresh();
      return;
    }

    if (command == 'show_today_summary') {
      ref.read(timeFilterProvider.notifier).state = TimeFilter.today;
      ref.read(mainTabIndexProvider.notifier).state = 0;
      navigatorKey.currentState?.popUntil((route) => route.isFirst);
      return;
    }

    if (command.startsWith('budget_limit:')) {
      ref.read(transactionListProvider.notifier).refresh();
      ref.read(categoriesProvider.notifier).refresh();
      ref.read(mainTabIndexProvider.notifier).state = 0;
      navigatorKey.currentState?.popUntil((route) => route.isFirst);
      return;
    }

    if (command.startsWith('open_tx:') || command.startsWith('open_tx_selector:')) {
      final bool openSelector = command.startsWith('open_tx_selector:');
      final String idPart = command.split(':').last;
      final int? txId = int.tryParse(idPart);
      if (txId == null) return;

      // Refresh SQLite state so background SMS inserts are guaranteed visible
      ref.read(transactionListProvider.notifier).refresh();
      ref.read(categoriesProvider.notifier).refresh();

      // Ensure Transaction History shows All transactions and becomes active
      ref.read(historyFilterProvider.notifier).state = 'All';
      ref.read(mainTabIndexProvider.notifier).state = 1;
      navigatorKey.currentState?.popUntil((route) => route.isFirst);

      _highlightNonce++;
      ref.read(highlightedTransactionProvider.notifier).state =
          HighlightedTransactionRequest(
        transactionId: txId,
        openCategorySelector: openSelector,
        nonce: _highlightNonce,
      );

      // Mark notification as handled once opened inside the app
      NotificationService().cancelNotification(txId);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _navSub?.cancel();
    IsolateNameServer.removePortNameMapping('budgify_refresh');
    _port.close();
    super.dispose();
  }

  Future<void> _requestPermissions() async {
    Map<Permission, PermissionStatus> statuses = await [
      Permission.sms,
      Permission.notification,
    ].request();

    if (statuses[Permission.sms] == PermissionStatus.granted) {
      SmsListenerService().init();
    } else {
      debugPrint("SMS Permission Denied");
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeProvider);
    return MaterialApp(
      navigatorKey: navigatorKey,
      title: AppStrings.appName,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      home: const MainPage(),
      debugShowCheckedModeBanner: false,
    );
  }
}
