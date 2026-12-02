import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/constants.dart';
import '../../core/services/database_backup_service.dart';
import '../../core/theme.dart';
import '../../data/database/database_helper.dart';
import '../../data/models/category_model.dart';
import '../../providers/categories_provider.dart';
import '../../providers/transaction_provider.dart';
import '../../widgets/import_transactions_modal.dart';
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

      final StringBuffer csvBuffer = StringBuffer();
      csvBuffer.writeln('Date,Amount,Merchant,Type,Category,Note');

      for (var t in transactions) {
        final category = categories.firstWhere(
          (c) => c.id == t.categoryId,
          orElse: () => CategoryModel(
            id: 6,
            name: 'Other',
            icon: '📦',
            color: '0xFF9E9E9E',
          ),
        ).name;
        final date = DateFormat('yyyy-MM-dd HH:mm:ss').format(t.timestamp);
        final amount = t.amount.toStringAsFixed(2);
        final merchant = t.merchant.replaceAll('"', '""');
        final type = t.type;
        final note = (t.note ?? '').replaceAll('"', '""');

        csvBuffer.writeln('"$date","$amount","$merchant","$type","$category","$note"');
      }

      final directory = await getTemporaryDirectory();
      final String timestampStr =
          DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final String filePath =
          '${directory.path}/transactions_$timestampStr.csv';
      final File file = File(filePath);

      await file.writeAsString(csvBuffer.toString());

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

  Future<void> _createDatabaseBackup(BuildContext context) async {
    try {
      final dbHelper = DatabaseHelper();
      final db = await dbHelper.database;
      final backupPath = await DatabaseBackupService().createVerifiedBackup(
        db,
        db.path,
        force: true,
      );
      if (!context.mounted) return;
      if (backupPath != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Verified backup saved: ${p.basename(backupPath)}'),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not create database backup')),
        );
      }
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Backup failed: $e')),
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
                  title: 'Import Transactions',
                  subtitle:
                      'Restore previous transactions from CSV or JSON file / text',
                  onTap: () {
                    showImportTransactionsModal(context, ref);
                  },
                ),
                _buildSettingsTile(
                  context,
                  icon: Icons.download,
                  title: 'Export Transactions',
                  subtitle: 'Backup your transactions as CSV file',
                  onTap: () => _exportTransactions(context, ref),
                ),
                _buildSettingsTile(
                  context,
                  icon: Icons.shield_outlined,
                  title: 'Database Snapshot Backup',
                  subtitle: 'Create a verified local SQLite backup safely',
                  onTap: () => _createDatabaseBackup(context),
                ),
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
