import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/constants.dart';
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
        await Share.shareXFiles([XFile(filePath)], text: 'Budify Transactions');
      }
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to export: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text(
          'Settings',
          style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.textDark),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: const IconThemeData(color: AppColors.textDark),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16.0),
        children: [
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
            subtitle: 'Restore previous transactions from CSV or JSON file / text',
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
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 8,
            offset: const Offset(0, 2),
          )
        ],
      ),
      child: ListTile(
        leading: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.1),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: AppColors.primary),
        ),
        title: Text(
          title,
          style: const TextStyle(
            fontWeight: FontWeight.bold,
            color: AppColors.textDark,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: const TextStyle(color: AppColors.textLight, fontSize: 13),
        ),
        trailing: const Icon(Icons.arrow_forward_ios, size: 16, color: Colors.grey),
        onTap: onTap,
      ),
    );
  }
}
