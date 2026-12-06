import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/constants.dart';
import '../core/services/import_service.dart';
import '../providers/categories_provider.dart';
import '../providers/transaction_provider.dart';

void showImportTransactionsModal(BuildContext context, WidgetRef ref) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => const _ImportTransactionsModal(),
  );
}

class _ImportTransactionsModal extends ConsumerStatefulWidget {
  const _ImportTransactionsModal();

  @override
  ConsumerState<_ImportTransactionsModal> createState() =>
      _ImportTransactionsModalState();
}

class _ImportTransactionsModalState
    extends ConsumerState<_ImportTransactionsModal> {
  final TextEditingController _pasteController = TextEditingController();
  bool _isLoading = false;
  bool _showPasteArea = false;

  @override
  void dispose() {
    _pasteController.dispose();
    super.dispose();
  }

  Future<void> _importFromFile() async {
    setState(() => _isLoading = true);
    try {
      final result = await TransactionImportService().pickAndImportFile();
      if (!mounted) return;
      setState(() => _isLoading = false);
      _handleResult(result);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Import failed: $e')),
      );
    }
  }

  Future<void> _importFromPastedText() async {
    final text = _pasteController.text.trim();
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please paste your CSV or JSON data first.')),
      );
      return;
    }

    setState(() => _isLoading = true);
    try {
      final result = await TransactionImportService().importFromString(text);
      if (!mounted) return;
      setState(() => _isLoading = false);
      _handleResult(result);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Import failed: $e')),
      );
    }
  }

  void _handleResult(ImportResult result) {
    if (result.success) {
      // Refresh both categories (custom/limits restored) and transactions immediately
      ref.read(categoriesProvider.notifier).refresh();
      ref.read(transactionListProvider.notifier).refresh();

      Navigator.pop(context);
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.check_circle, color: Color(0xFF4CAF50)),
              SizedBox(width: 8),
              Text('Import Complete'),
            ],
          ),
          content: Text(
            'Successfully imported ${result.totalImported} transaction(s)!'
            '${result.categoriesCreated > 0 ? '\nRestored ${result.categoriesCreated} custom category(s).' : ''}'
            '${result.totalSkipped > 0 ? '\n(${result.totalSkipped} duplicate/invalid rows skipped)' : ''}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    } else if (result.errorMessage != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Import error: ${result.errorMessage}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: colorScheme.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const Icon(Icons.upload_file, color: AppColors.primary, size: 26),
                    const SizedBox(width: 10),
                    Text(
                      'Import Transactions',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ],
                ),
                IconButton(
                  icon: Icon(Icons.close, color: colorScheme.onSurfaceVariant),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Restore your previously saved transactions from a CSV file (e.g. from the Budify CSV export) or JSON backup.',
              style: TextStyle(color: colorScheme.onSurfaceVariant, fontSize: 13),
            ),
            const SizedBox(height: 20),
            if (_isLoading)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(32.0),
                  child: Column(
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 16),
                      Text('Importing and processing transactions...'),
                    ],
                  ),
                ),
              )
            else ...[
              // Option 1: File Picker Button
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    elevation: 0,
                  ),
                  onPressed: _importFromFile,
                  icon: const Icon(Icons.folder_open),
                  label: const Text(
                    'Select CSV / Backup File',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // Option 2: Paste Raw Data Toggle
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 46),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: () {
                  setState(() {
                    _showPasteArea = !_showPasteArea;
                  });
                },
                icon: Icon(
                  _showPasteArea ? Icons.keyboard_arrow_up : Icons.content_paste,
                  size: 18,
                ),
                label: Text(
                  _showPasteArea ? 'Hide Text Area' : 'Or Paste CSV / Backup Text Directly',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),

              if (_showPasteArea) ...[
                const SizedBox(height: 14),
                TextField(
                  controller: _pasteController,
                  maxLines: 6,
                  style: TextStyle(color: colorScheme.onSurface),
                  decoration: InputDecoration(
                    hintText: 'Paste CSV text here...\ne.g.\nDate,Amount,Merchant,Type,Category,Note\n2026-06-15 14:30:00,450.00,Swiggy,DEBIT,Food,Dinner',
                    filled: true,
                    fillColor: colorScheme.surfaceContainerHighest,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: colorScheme.outlineVariant),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF2E7D32),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: _importFromPastedText,
                    child: const Text(
                      'Import Pasted Transactions',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
