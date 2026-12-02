import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/transaction_provider.dart';
import '../../providers/categories_provider.dart';
import '../../core/constants.dart';
import '../../core/services/notification_service.dart';
import '../../data/models/transaction_model.dart';
import '../../data/models/category_model.dart';
import '../../widgets/transaction_edit_sheet.dart';
import '../../widgets/import_transactions_modal.dart';
import '../settings/settings_screen.dart';

class HistoryPage extends ConsumerStatefulWidget {
  final String? initialFilter;
  const HistoryPage({super.key, this.initialFilter});

  @override
  ConsumerState<HistoryPage> createState() => _HistoryPageState();
}

// To view the past transactions
class _HistoryPageState extends ConsumerState<HistoryPage>
    with WidgetsBindingObserver {
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  late String _localFilter;

  int? _activeHighlightId;
  int _lastHandledNonce = -1;
  int _lastOpenedSelectorNonce = -1;
  Timer? _highlightTimer;
  final Map<int, GlobalKey> _itemKeys = {};

  bool get _usesGlobalFilter => widget.initialFilter == null;

  @override
  void initState() {
    super.initState();
    _localFilter = widget.initialFilter ?? 'All';
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _searchController.dispose();
    _scrollController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(transactionListProvider.notifier).refresh();
    }
  }

  Future<void> _exportTransactions(
    List<TransactionModel> transactions,
    List<CategoryModel> categories,
  ) async {
    try {
      if (transactions.isEmpty) {
        if (!mounted) return;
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
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to export: $e')),
      );
    }
  }

  List<TransactionModel> _applyFiltersAndSearch(
    List<TransactionModel> list,
    List<CategoryModel> categories,
    String selectedFilter,
  ) {
    return list.where((t) {
      final category = categories.firstWhere(
        (c) => c.id == t.categoryId,
        orElse: () => CategoryModel(
          id: 6,
          name: 'Other',
          icon: '📦',
          color: '0xFF9E9E9E',
        ),
      );

      bool matchesFilter = true;
      if (selectedFilter == 'Categorized') {
        matchesFilter = t.isCategorized;
      } else if (selectedFilter == 'Uncategorized') {
        matchesFilter = !t.isCategorized;
      } else if (selectedFilter != 'All') {
        matchesFilter = category.name == selectedFilter;
      }

      bool matchesSearch = true;
      if (_searchQuery.isNotEmpty) {
        final query = _searchQuery.toLowerCase();
        matchesSearch = t.merchant.toLowerCase().contains(query) ||
            category.name.toLowerCase().contains(query) ||
            t.amount.toString().contains(query);
      }

      return matchesFilter && matchesSearch;
    }).toList();
  }

  void _handleHighlightIfNeeded(
    HighlightedTransactionRequest? request,
    List<TransactionModel> filtered,
  ) {
    if (request == null || !_usesGlobalFilter) return;

    final int idx =
        filtered.indexWhere((t) => t.id == request.transactionId);
    if (idx == -1) return;

    final bool isNewNonce = _lastHandledNonce != request.nonce;
    if (isNewNonce) {
      _lastHandledNonce = request.nonce;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _activeHighlightId = request.transactionId;
          if (_searchQuery.isNotEmpty) {
            _searchQuery = '';
            _searchController.clear();
          }
        });

        _highlightTimer?.cancel();
        _highlightTimer = Timer(const Duration(seconds: 6), () {
          if (mounted) {
            setState(() {
              _activeHighlightId = null;
            });
          }
        });

        // Scroll cleanly to bring highlighted item into view
        if (_scrollController.hasClients) {
          final estimatedOffset = (idx * 84.0)
              .clamp(0.0, _scrollController.position.maxScrollExtent);
          _scrollController
              .animateTo(
                estimatedOffset,
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutCubic,
              )
              .then((_) {
            final keyContext = _itemKeys[request.transactionId]?.currentContext;
            if (keyContext != null && keyContext.mounted) {
              Scrollable.ensureVisible(
                keyContext,
                duration: const Duration(milliseconds: 250),
                alignment: 0.25,
              );
            }
          });
        }

        if (request.openCategorySelector &&
            _lastOpenedSelectorNonce != request.nonce) {
          _lastOpenedSelectorNonce = request.nonce;
          _openEditSheet(filtered[idx]);
        }
      });
    }
  }

  void _openEditSheet(TransactionModel transaction) {
    if (transaction.id != null) {
      NotificationService().cancelNotification(transaction.id!);
    }
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return TransactionEditSheet(transaction: transaction);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final transactionsAsync = ref.watch(transactionListProvider);
    final categories = ref.watch(categoriesProvider);
    final highlightRequest = ref.watch(highlightedTransactionProvider);
    final String selectedFilter = _usesGlobalFilter
        ? ref.watch(historyFilterProvider)
        : _localFilter;

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDarkMode = theme.brightness == Brightness.dark;

    // Trigger highlight scrolling whenever new request arrives and list has loaded
    if (highlightRequest != null &&
        _usesGlobalFilter &&
        _lastHandledNonce != highlightRequest.nonce) {
      if (_searchQuery.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            setState(() {
              _searchQuery = '';
              _searchController.clear();
            });
          }
        });
      }
      transactionsAsync.whenData((list) {
        final filtered = _applyFiltersAndSearch(list, categories, selectedFilter);
        _handleHighlightIfNeeded(highlightRequest, filtered);
      });
    }

    final List<String> filters = ['All', 'Categorized', 'Uncategorized'];
    filters.addAll(categories.map((c) => c.name));

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: Text(
          'History',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: colorScheme.onSurface,
          ),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: colorScheme.onSurface),
        actions: [
          transactionsAsync.maybeWhen(
            data: (transactions) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: Icon(Icons.upload_file, color: colorScheme.onSurface),
                  tooltip: 'Import Transactions',
                  onPressed: () => showImportTransactionsModal(context, ref),
                ),
                IconButton(
                  icon: Icon(Icons.download, color: colorScheme.onSurface),
                  tooltip: 'Export to CSV',
                  onPressed: () =>
                      _exportTransactions(transactions, categories),
                ),
              ],
            ),
            orElse: () => IconButton(
              icon: Icon(Icons.upload_file, color: colorScheme.onSurface),
              tooltip: 'Import Transactions',
              onPressed: () => showImportTransactionsModal(context, ref),
            ),
          ),
          IconButton(
            icon: Icon(Icons.settings, color: colorScheme.onSurface),
            tooltip: 'Settings',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const SettingsScreen()),
              );
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            child: TextField(
              controller: _searchController,
              style: TextStyle(color: colorScheme.onSurface),
              decoration: InputDecoration(
                hintText: 'Search merchant, amount, or category...',
                hintStyle: TextStyle(color: colorScheme.onSurfaceVariant),
                prefixIcon:
                    Icon(Icons.search, color: colorScheme.onSurfaceVariant),
                filled: true,
                fillColor: theme.cardColor,
                contentPadding: const EdgeInsets.symmetric(vertical: 0),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(20),
                  borderSide: BorderSide(
                    color: colorScheme.outlineVariant.withValues(alpha: 0.5),
                  ),
                ),
              ),
              onChanged: (value) {
                setState(() {
                  _searchQuery = value;
                });
              },
            ),
          ),
          const SizedBox(height: 12),

          SizedBox(
            height: 40,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: filters.length,
              itemBuilder: (context, index) {
                final filter = filters[index];
                final isSelected = selectedFilter == filter;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(
                      filter,
                      style: TextStyle(
                        color:
                            isSelected ? Colors.white : colorScheme.onSurface,
                        fontWeight:
                            isSelected ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                    selected: isSelected,
                    onSelected: (selected) {
                      if (selected) {
                        if (_usesGlobalFilter) {
                          ref.read(historyFilterProvider.notifier).state =
                              filter;
                        } else {
                          setState(() {
                            _localFilter = filter;
                          });
                        }
                      }
                    },
                    selectedColor: AppColors.primary,
                    backgroundColor: theme.cardColor,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                      side: BorderSide(
                        color: isSelected
                            ? Colors.transparent
                            : colorScheme.outlineVariant
                                .withValues(alpha: 0.4),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),

          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                return ref.read(transactionListProvider.notifier).refresh();
              },
              child: transactionsAsync.when(
                data: (allTransactions) {
                  final filtered = _applyFiltersAndSearch(
                    allTransactions,
                    categories,
                    selectedFilter,
                  );

                  if (filtered.isEmpty) {
                    return ListView(
                      children: [
                        SizedBox(
                            height: MediaQuery.of(context).size.height * 0.2),
                        Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.search_off,
                                size: 64,
                                color: colorScheme.onSurfaceVariant
                                    .withValues(alpha: 0.4),
                              ),
                              const SizedBox(height: 16),
                              Text(
                                'No transactions found',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Try adjusting your search or filters.',
                                style: TextStyle(
                                  color: colorScheme.onSurfaceVariant
                                      .withValues(alpha: 0.8),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    );
                  }

                  return ListView.builder(
                    controller: _scrollController,
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.only(bottom: 80),
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final transaction = filtered[index];
                      final int? txId = transaction.id;
                      final bool isHighlighted =
                          txId != null && _activeHighlightId == txId;
                      final GlobalKey? itemKey = txId != null
                          ? (_itemKeys[txId] ??= GlobalKey())
                          : null;

                      return Dismissible(
                        key: ValueKey('tx_${transaction.id ?? identityHashCode(transaction)}'),
                        direction: DismissDirection.endToStart,
                        background: Container(
                          color: AppColors.error,
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.only(right: 20),
                          margin: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          child: const Icon(Icons.delete, color: Colors.white),
                        ),
                        confirmDismiss: (direction) async {
                          return await showDialog(
                            context: context,
                            builder: (BuildContext context) {
                              return AlertDialog(
                                title: const Text("Confirm"),
                                content: const Text(
                                    "Are you sure you want to delete this transaction?"),
                                actions: <Widget>[
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.of(context).pop(false),
                                    child: const Text("CANCEL"),
                                  ),
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.of(context).pop(true),
                                    child: const Text(
                                      "DELETE",
                                      style: TextStyle(color: AppColors.error),
                                    ),
                                  ),
                                ],
                              );
                            },
                          );
                        },
                        onDismissed: (direction) {
                          if (txId != null) {
                            _itemKeys.remove(txId);
                            ref
                                .read(transactionListProvider.notifier)
                                .deleteTransaction(txId);
                          }
                        },
                        child: Container(
                          key: itemKey,
                          child: _TransactionTile(
                            transaction: transaction,
                            isHighlighted: isHighlighted,
                            isDarkMode: isDarkMode,
                            onTap: () => _openEditSheet(transaction),
                          ),
                        ),
                      );
                    },
                  );
                },
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (err, stack) => Center(child: Text('Error: $err')),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TransactionTile extends ConsumerWidget {
  final TransactionModel transaction;
  final bool isHighlighted;
  final bool isDarkMode;
  final VoidCallback onTap;

  const _TransactionTile({
    required this.transaction,
    required this.isHighlighted,
    required this.isDarkMode,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categories = ref.watch(categoriesProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final category = categories.firstWhere(
      (c) => c.id == transaction.categoryId,
      orElse: () => CategoryModel(
        id: 6,
        name: 'Other',
        icon: '📦',
        color: '0xFF9E9E9E',
      ),
    );

    final bool isDebit = transaction.type == 'DEBIT';
    final Color amountColor =
        isDebit ? colorScheme.onSurface : AppColors.secondary;
    final bool isUncategorized = !transaction.isCategorized;
    final Color categoryColor = Color(
      int.parse(category.color.replaceAll('0x', ''), radix: 16),
    );

    final Color baseCardColor = theme.cardColor;
    final Color tileColor = isHighlighted
        ? Color.alphaBlend(
            AppColors.primary.withValues(alpha: isDarkMode ? 0.24 : 0.10),
            baseCardColor,
          )
        : baseCardColor;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: tileColor,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: isHighlighted
                ? AppColors.primary.withValues(alpha: 0.22)
                : Colors.black.withValues(alpha: isDarkMode ? 0.2 : 0.02),
            blurRadius: isHighlighted ? 14 : 8,
            offset: const Offset(0, 2),
          )
        ],
        border: Border.all(
          color: isHighlighted
              ? AppColors.primary
              : (isUncategorized
                  ? Colors.amber.withValues(alpha: 0.4)
                  : Colors.transparent),
          width: isHighlighted ? 2.0 : 1.0,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          leading: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: categoryColor.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Text(
                isUncategorized ? '❓' : category.icon,
                style: const TextStyle(fontSize: 24),
              ),
            ),
          ),
          title: Text(
            transaction.merchant,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 16,
              color: colorScheme.onSurface,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: (isUncategorized ? Colors.amber : categoryColor)
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      isUncategorized ? 'Tap to Categorize' : category.name,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: isUncategorized
                            ? (isDarkMode
                                ? Colors.amber.shade300
                                : Colors.amber.shade900)
                            : categoryColor,
                      ),
                    ),
                  ),
                  Text(
                    DateFormat('dd MMM, hh:mm a').format(transaction.timestamp),
                    style: TextStyle(
                      fontSize: 12,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ),
          trailing: Text(
            '${isDebit ? '' : '+'}${AppStrings.currency}${transaction.amount.toStringAsFixed(0)}',
            style: TextStyle(
              color: amountColor,
              fontWeight: FontWeight.bold,
              fontSize: 16,
            ),
          ),
          onTap: onTap,
        ),
      ),
    );
  }
}
