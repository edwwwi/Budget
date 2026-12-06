import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../core/constants.dart';

class AppRestrictionsScreen extends StatefulWidget {
  const AppRestrictionsScreen({super.key});

  @override
  State<AppRestrictionsScreen> createState() => _AppRestrictionsScreenState();
}

class _AppRestrictionsScreenState extends State<AppRestrictionsScreen>
    with WidgetsBindingObserver {
  bool _isLoading = true;
  PermissionStatus _smsStatus = PermissionStatus.denied;
  PermissionStatus _notifStatus = PermissionStatus.denied;
  PermissionStatus _batteryStatus = PermissionStatus.denied;
  PermissionStatus _alarmStatus = PermissionStatus.denied;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkStatuses();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkStatuses();
    }
  }

  Future<void> _checkStatuses() async {
    final sms = await Permission.sms.status;
    final notif = await Permission.notification.status;
    final battery = await Permission.ignoreBatteryOptimizations.status;
    final alarm = await Permission.scheduleExactAlarm.status;

    if (!mounted) return;
    setState(() {
      _smsStatus = sms;
      _notifStatus = notif;
      _batteryStatus = battery;
      _alarmStatus = alarm;
      _isLoading = false;
    });
  }

  Future<void> _requestPermission(Permission permission) async {
    final result = await permission.request();
    await _checkStatuses();
    if (!mounted) return;
    if (!result.isGranted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'If Android blocks this for a sideloaded APK, open App Settings → tap ⋮ → Allow restricted settings.',
          ),
          duration: Duration(seconds: 4),
        ),
      );
    }
  }

  bool get _allHealthy =>
      _smsStatus.isGranted &&
      _notifStatus.isGranted &&
      _batteryStatus.isGranted &&
      _alarmStatus.isGranted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDarkMode = theme.brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: Text(
          'Permissions & Restrictions',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: colorScheme.onSurface,
          ),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: colorScheme.onSurface),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // Overall Health Banner
                Container(
                  padding: const EdgeInsets.all(16),
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: (_allHealthy ? Colors.green : Colors.amber)
                        .withValues(alpha: isDarkMode ? 0.16 : 0.12),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: (_allHealthy ? Colors.green : Colors.amber)
                          .withValues(alpha: 0.45),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _allHealthy
                            ? Icons.verified_user_rounded
                            : Icons.warning_amber_rounded,
                        color: _allHealthy ? Colors.green : Colors.amber,
                        size: 28,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _allHealthy
                              ? 'All permissions and background restrictions are properly configured.'
                              : 'Action recommended: grant any restricted items below so SMS tracking and alerts never pause.',
                          style: TextStyle(
                            color: colorScheme.onSurface,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                _buildPermissionCard(
                  context,
                  icon: Icons.sms_outlined,
                  title: 'SMS Auto-Detection',
                  description:
                      'Allows TRACKit to read incoming bank debit/credit SMS automatically.',
                  status: _smsStatus,
                  isDarkMode: isDarkMode,
                  onAction: () => _requestPermission(Permission.sms),
                ),
                _buildPermissionCard(
                  context,
                  icon: Icons.notifications_active_outlined,
                  title: 'Transaction & Budget Notifications',
                  description:
                      'Shows instant categorization alerts and category budget limit warnings.',
                  status: _notifStatus,
                  isDarkMode: isDarkMode,
                  onAction: () => _requestPermission(Permission.notification),
                ),
                _buildPermissionCard(
                  context,
                  icon: Icons.battery_saver_outlined,
                  title: 'Unrestricted Background Battery',
                  description:
                      'Prevents Android from putting SMS detection or daily summaries to sleep.',
                  status: _batteryStatus,
                  isDarkMode: isDarkMode,
                  actionLabel: 'Set Unrestricted',
                  onAction: () =>
                      _requestPermission(Permission.ignoreBatteryOptimizations),
                ),
                _buildPermissionCard(
                  context,
                  icon: Icons.alarm_outlined,
                  title: 'Exact Daily Summary Alarm',
                  description:
                      'Allows the 11:00 PM daily spending summary to fire on time.',
                  status: _alarmStatus,
                  isDarkMode: isDarkMode,
                  onAction: () =>
                      _requestPermission(Permission.scheduleExactAlarm),
                ),

                const SizedBox(height: 8),

                // Android 13/14+ Restricted Settings Guide
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: theme.cardColor,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: colorScheme.outlineVariant.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Android "Restricted Settings" Fix (Sideloaded APK)',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'If Android greys out SMS or Notification access:\n'
                        '1. Tap "Open Android App Settings" below.\n'
                        '2. Tap the 3-dot menu (⋮) in the top-right corner.\n'
                        '3. Select "Allow restricted settings".\n'
                        '4. Go to Permissions → SMS → Allow, and Battery → Unrestricted.',
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.45,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.primary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: openAppSettings,
                          icon: const Icon(Icons.settings_applications),
                          label: const Text('Open Android App Settings'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildPermissionCard(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String description,
    required PermissionStatus status,
    required bool isDarkMode,
    required VoidCallback onAction,
    String actionLabel = 'Allow',
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bool granted = status.isGranted;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDarkMode ? 0.2 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          )
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: (granted ? Colors.green : AppColors.primary)
                  .withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              color: granted ? Colors.green : AppColors.primary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: (granted ? Colors.green : Colors.orange)
                            .withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        granted ? 'OK' : 'Restricted',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: granted
                              ? Colors.green.shade400
                              : Colors.orange.shade400,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  style: TextStyle(
                    fontSize: 12,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                if (!granted) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: onAction,
                        child: Text(actionLabel),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: openAppSettings,
                        child: const Text('App Settings'),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
