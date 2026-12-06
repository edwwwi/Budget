import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/constants.dart';
import '../../core/services/database_backup_service.dart';
import '../../core/services/monthly_csv_backup_service.dart';
import '../../core/theme.dart';
import '../../data/database/database_helper.dart';
import '../../providers/categories_provider.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/transaction_provider.dart';
import '../../widgets/import_transactions_modal.dart';
import 'app_restrictions_screen.dart';
import 'manage_categories_screen.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Future<void> _exportTransactions(BuildContext context, WidgetRef ref) async {
    try {
      final transactionsAsync = ref.read(transactionListProvider);
      final categories = ref.read(categoriesProvider);

      final transactions = transactionsAsync.value ?? [];

      if (transactions.isEmpty) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No transactions to export')),
        );
        return;
      }

      final String csvContent =
          buildTransactionsCsvContent(transactions, categories);

      final directory = await getTemporaryDirectory();
      final String timestampStr =
          DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final String filePath =
          '${directory.path}/transactions_$timestampStr.csv';
      final File file = File(filePath);

      await file.writeAsString(csvContent);

      if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(filePath)],
            text: 'TRACKit Transactions',
          ),
        );
      }
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to export: $e')),
      );
    }
  }

  Future<void> _createAndExportDatabaseBackup(BuildContext context) async {
    try {
      final result = await MonthlyCsvBackupService().createCompleteBackupNow(
        allowPublicExport: true,
      );

      if (!context.mounted) return;
      if (result.dbPath == null && result.csvPath == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not create complete backup')),
        );
        return;
      }

      await showDialog<void>(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.shield_outlined, color: Color(0xFF4CAF50)),
              SizedBox(width: 8),
              Expanded(child: Text('Complete Backup Saved')),
            ],
          ),
          content: Text(
            'Backed up ${result.transactionCount} transaction(s) and '
            '${result.categoryCount} category(s) (including custom categories, icons & monthly limits).\n\n'
            'Saved directly to Device Storage:\n'
            '• DB: ${result.dbPath ?? 'Internal archive'}\n'
            '• CSV: ${result.csvPath ?? 'Internal archive'}\n\n'
            'Both files in Downloads/TRACKit remain safe even if you uninstall the app.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('OK'),
            ),
            if (result.shareableDbPath != null)
              ElevatedButton.icon(
                icon: const Icon(Icons.share),
                label: const Text('Share / Drive'),
                onPressed: () async {
                  Navigator.pop(dialogCtx);
                  await SharePlus.instance.share(
                    ShareParams(
                      files: [XFile(result.shareableDbPath!)],
                      text: 'TRACKit Full Backup',
                    ),
                  );
                },
              ),
          ],
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Backup failed: $e')),
      );
    }
  }

  Future<void> _restoreDatabaseBackup(
    BuildContext context,
    WidgetRef ref,
  ) async {
    try {
      final picked = await FilePicker.pickFiles(
        type: FileType.any,
        allowMultiple: false,
      );
      if (picked == null || picked.files.isEmpty) return;

      final pickedFile = picked.files.first;
      String? sourcePath = pickedFile.path;
      if (sourcePath == null && pickedFile.bytes != null) {
        final tmpDir = await getTemporaryDirectory();
        final tmpFile = File(p.join(tmpDir.path, 'restore_candidate.db'));
        await tmpFile.writeAsBytes(pickedFile.bytes!);
        sourcePath = tmpFile.path;
      }

      if (sourcePath == null) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not read the selected file.')),
        );
        return;
      }

      final backupService = DatabaseBackupService();
      final validation = await backupService.validateBackupFile(sourcePath);

      if (!context.mounted) return;
      if (!validation.isValid) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(validation.errorMessage ?? 'Invalid backup file.'),
          ),
        );
        return;
      }

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogCtx) => AlertDialog(
          title: const Text('Restore Database Backup?'),
          content: Text(
            'Found ${validation.transactionCount} transaction(s) and '
            '${validation.categoryCount} category(s) in this backup.\n\n'
            'A safety snapshot of your current data will be kept first before restoring.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx, false),
              child: const Text('CANCEL'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(dialogCtx, true),
              child: const Text('RESTORE'),
            ),
          ],
        ),
      );

      if (confirmed != true) return;

      final dbHelper = DatabaseHelper();
      final activeDbPath = await dbHelper.getDatabaseFilePath();
      final result = await backupService.restoreFromFile(
        sourcePath: sourcePath,
        activeDbPath: activeDbPath,
        closeDb: dbHelper.closeDatabase,
        openDb: () => dbHelper.database,
      );

      if (!context.mounted) return;
      if (result.isValid) {
        await ref.read(categoriesProvider.notifier).refresh();
        await ref.read(transactionListProvider.notifier).refresh();
        ref.read(dashboardReloadNonceProvider.notifier).state++;

        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Restored ${result.transactionCount} transaction(s) and ${result.categoryCount} category(s).',
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(result.errorMessage ?? 'Restore failed.')),
        );
      }
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Restore failed: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDarkMode = ref.watch(themeProvider) == ThemeMode.dark;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: Text(
          'Settings',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: colorScheme.onSurface,
          ),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: colorScheme.onSurface),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16.0),
              children: [
                // Persistent Dark Mode Toggle
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: theme.cardColor,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black
                            .withValues(alpha: isDarkMode ? 0.2 : 0.03),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      )
                    ],
                  ),
                  child: SwitchListTile(
                    secondary: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        isDarkMode ? Icons.dark_mode : Icons.light_mode,
                        color: AppColors.primary,
                      ),
                    ),
                    title: Text(
                      'Dark Mode',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    subtitle: Text(
                      isDarkMode ? 'Dark theme enabled' : 'Light theme enabled',
                      style: TextStyle(
                        color: colorScheme.onSurfaceVariant,
                        fontSize: 13,
                      ),
                    ),
                    value: isDarkMode,
                    activeThumbColor: AppColors.primary,
                    onChanged: (value) {
                      ref.read(themeProvider.notifier).setThemeMode(
                            value ? ThemeMode.dark : ThemeMode.light,
                          );
                    },
                  ),
                ),
                _buildSettingsTile(
                  context,
                  icon: Icons.verified_user_outlined,
                  title: 'Permissions & App Restrictions',
                  subtitle:
                      'Check SMS access, battery unrestricted & Android restricted settings',
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const AppRestrictionsScreen(),
                      ),
                    );
                  },
                ),
                _buildSettingsTile(
                  context,
                  icon: Icons.category,
                  title: 'Manage Categories & Budgets',
                  subtitle: 'Set monthly limits, icons, or add new categories',
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const ManageCategoriesScreen(),
                      ),
                    );
                  },
                ),
                _buildSettingsTile(
                  context,
                  icon: Icons.upload_file,
                  title: 'Import Transactions (CSV / JSON)',
                  subtitle:
                      'Restore previous transactions from CSV or JSON file / text',
                  onTap: () {
                    showImportTransactionsModal(context, ref);
                  },
                ),
                _buildSettingsTile(
                  context,
                  icon: Icons.download,
                  title: 'Export Transactions (CSV)',
                  subtitle: 'Share or save your transactions as a CSV file',
                  onTap: () => _exportTransactions(context, ref),
                ),
                _buildSettingsTile(
                  context,
                  icon: Icons.shield_outlined,
                  title: 'Save Complete Backup (.db + .csv)',
                  subtitle:
                      'Save full DB & CSV (with categories & limits) to Downloads/TRACKit',
                  onTap: () => _createAndExportDatabaseBackup(context),
                ),
                _buildSettingsTile(
                  context,
                  icon: Icons.restore_page_outlined,
                  title: 'Restore Database Backup (.db)',
                  subtitle: 'Restore full data from a saved .db backup file',
                  onTap: () => _restoreDatabaseBackup(context, ref),
                ),
                const _AutoMonthlyCsvTile(),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 14.0, top: 6.0),
              child: Text(
                'made by, edwin',
                style: TextStyle(
                  fontSize: 12,
                  color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
                  letterSpacing: 0.3,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingsTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDarkMode = theme.brightness == Brightness.dark;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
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
      child: ListTile(
        leading: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: AppColors.primary),
        ),
        title: Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: colorScheme.onSurface,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: TextStyle(color: colorScheme.onSurfaceVariant, fontSize: 13),
        ),
        trailing: Icon(
          Icons.arrow_forward_ios,
          size: 16,
          color: colorScheme.onSurfaceVariant,
        ),
        onTap: onTap,
      ),
    );
  }
}

class _AutoMonthlyCsvTile extends StatefulWidget {
  const _AutoMonthlyCsvTile();

  @override
  State<_AutoMonthlyCsvTile> createState() => _AutoMonthlyCsvTileState();
}

class _AutoMonthlyCsvTileState extends State<_AutoMonthlyCsvTile> {
  MonthlyCsvBackupInfo? _info;
  bool _runningNow = false;

  @override
  void initState() {
    super.initState();
    _loadInfo();
  }

  Future<void> _loadInfo() async {
    final info = await MonthlyCsvBackupService().getBackupInfo();
    if (mounted) {
      setState(() {
        _info = info;
      });
    }
  }

  Future<void> _runNow() async {
    if (_runningNow) return;
    setState(() => _runningNow = true);
    final savedPath = await MonthlyCsvBackupService().runMonthlyBackupIfNeeded(
      allowPublicExport: true,
      forceNewFile: true,
    );
    await _loadInfo();
    if (!mounted) return;
    setState(() => _runningNow = false);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          savedPath != null
              ? 'Monthly CSV backup saved to $savedPath'
              : 'No transactions available to back up yet.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDarkMode = theme.brightness == Brightness.dark;
    final bool enabled = _info?.enabled ?? true;

    String statusLine =
        'Automatically backs up all transactions to a new CSV every month (Downloads/TRACKit).';
    if (_info?.lastSavedLocation != null && _info!.lastSavedLocation!.isNotEmpty) {
      final dateStr = _info?.lastBackupAt != null
          ? DateFormat('dd MMM yyyy').format(_info!.lastBackupAt!)
          : (_info?.lastMonthKey ?? '');
      statusLine =
          'Last backup ($dateStr • ${_info?.lastTransactionCount ?? 0} tx):\n${_info!.lastSavedLocation}';
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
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
      child: Column(
        children: [
          SwitchListTile(
            secondary: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.event_repeat_rounded,
                color: AppColors.primary,
              ),
            ),
            title: Text(
              'Auto Monthly CSV Backup',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: colorScheme.onSurface,
              ),
            ),
            subtitle: Text(
              statusLine,
              style: TextStyle(
                color: colorScheme.onSurfaceVariant,
                fontSize: 12,
              ),
            ),
            value: enabled,
            activeThumbColor: AppColors.primary,
            onChanged: (val) async {
              await MonthlyCsvBackupService().setEnabled(val);
              await _loadInfo();
            },
          ),
          Padding(
            padding: const EdgeInsets.only(left: 16, right: 16, bottom: 10),
            child: Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _runningNow ? null : _runNow,
                icon: _runningNow
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.backup_outlined, size: 16),
                label: Text(_runningNow ? 'Backing up...' : 'Backup CSV Now'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
