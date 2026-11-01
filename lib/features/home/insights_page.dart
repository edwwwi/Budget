import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import '../../providers/transaction_provider.dart';
import '../../providers/categories_provider.dart';
import '../../data/models/category_model.dart';
import '../../core/constants.dart';
import '../../core/theme.dart';
import '../history/history_page.dart';
import '../../widgets/expense_heatmap.dart';

class InsightsPage extends ConsumerWidget {
  const InsightsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final breakdownAsync = ref.watch(categoryBreakdownProvider);
    final totalExpenseAsync = ref.watch(totalExpenseProvider);
    final uncategorizedAsync = ref.watch(uncategorizedTransactionsProvider);
    final categories = ref.watch(categoriesProvider);
    final isDarkMode = ref.watch(themeProvider) == ThemeMode.dark;
    final textColor = isDarkMode ? Colors.white : AppColors.textDark;
    final cardColor = isDarkMode ? const Color(0xFF1E1E1E) : AppColors.cardBackground;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text('Dashboard',
            style: TextStyle(fontWeight: FontWeight.bold, color: textColor)),
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        actions: [
          IconButton(
            icon: Icon(isDarkMode ? Icons.light_mode : Icons.dark_mode, color: textColor),
            onPressed: () {
              ref.read(themeProvider.notifier).state =
                  isDarkMode ? ThemeMode.light : ThemeMode.dark;
            },
          )
        ],
      ),
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        child: Padding(
          padding: const EdgeInsets.all(20.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Uncategorized Banner
              uncategorizedAsync.when(
                data: (list) {
                  if (list.isEmpty) return const SizedBox.shrink();
                  return GestureDetector(
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const HistoryPage(initialFilter: 'Uncategorized'),
                        ),
                      );
                    },
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 20),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.amber.shade100,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.amber.shade300),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.warning_amber_rounded, color: Colors.amber.shade800),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              '⚠ ${list.length} Expenses Need Categorization\nReview Now',
                              style: TextStyle(
                                color: Colors.amber.shade900,
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                            ),
                          ),
                          Icon(Icons.chevron_right, color: Colors.amber.shade800),
                        ],
                      ),
                    ),
                  );
                },
                loading: () => const SizedBox.shrink(),
                error: (_, __) => const SizedBox.shrink(),
              ),
              
              // Total Expense Card
              totalExpenseAsync.when(
                data: (amount) => _buildTotalExpenseCard(amount),
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, s) => Text('Error: $e'),
              ),
              const SizedBox(height: 20),

              // Time Filters
              _buildTimeFilters(context, ref, textColor),
              const SizedBox(height: 24),

              Text('Category Breakdown',
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: textColor)),
              const SizedBox(height: 16),

              // Donut Chart & List
              breakdownAsync.when(
                data: (data) {
                  if (data.isEmpty) {
                    return _buildEmptyState(cardColor);
                  }
                  final totalExpense =
                      data.values.fold(0.0, (sum, item) => sum + item);
                  final monthlySpending = ref.watch(categoryMonthlySpendingProvider);

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        decoration: BoxDecoration(
                          color: cardColor,
                          borderRadius: BorderRadius.circular(24),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.03),
                              blurRadius: 10,
                              spreadRadius: 2,
                            )
                          ],
                        ),
                        child: SizedBox(
                          height: 198,
                          child: PieChart(
                            key: ValueKey(data.length),
                            PieChartData(
                              sectionsSpace: 2,
                              centerSpaceRadius: 45,
                              sections: _generateSections(data, totalExpense, categories),
                            ),
                            swapAnimationDuration: Duration.zero,
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      // Breakdown List
                      ...data.entries.map((entry) {
                            final percentage = (entry.value / totalExpense * 100);
                            final category = categories.firstWhere(
                              (c) => c.name == entry.key,
                              orElse: () => CategoryModel(id: 6, name: entry.key, icon: '📦', color: '0xFF9E9E9E')
                            );
                            final color = Color(int.parse(category.color.replaceAll('0x', ''), radix: 16));
                            final monthSpent = monthlySpending[category.id] ?? entry.value;
                            final bool isBudgetReached = category.hasBudget && (entry.value >= category.monthlyLimit! || monthSpent >= category.monthlyLimit!);
                            final Color itemBgColor = isBudgetReached
                                ? (isDarkMode
                                    ? Color.alphaBlend(const Color(0xFFE53935).withValues(alpha: 0.22), cardColor)
                                    : Color.alphaBlend(const Color(0xFFE53935).withValues(alpha: 0.12), cardColor))
                                : cardColor;

                        return GestureDetector(
                          onTap: () => _showCategoryTransactions(context, ref, category),
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: itemBgColor,
                              borderRadius: BorderRadius.circular(20),
                              border: isBudgetReached
                                  ? Border.all(
                                      color: const Color(0xFFE53935).withValues(alpha: 0.40),
                                      width: 1.5,
                                    )
                                  : null,
                              boxShadow: [
                                BoxShadow(
                                  color: isBudgetReached
                                      ? const Color(0xFFE53935).withValues(alpha: 0.06)
                                      : Colors.black.withOpacity(0.02),
                                  blurRadius: 8,
                                  spreadRadius: 1,
                                )
                              ],
                            ),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  backgroundColor: isBudgetReached
                                      ? const Color(0xFFE53935).withValues(alpha: 0.2)
                                      : color.withOpacity(0.15),
                                  radius: 24,
                                  child: Text(category.icon, style: const TextStyle(fontSize: 20)),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Text(entry.key,
                                              style: TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 16,
                                                  color: textColor)),
                                          if (isBudgetReached) ...[
                                            const SizedBox(width: 6),
                                            Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFE53935).withValues(alpha: 0.15),
                                                borderRadius: BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                entry.value > category.monthlyLimit! ? 'Exceeded' : 'Limit Reached',
                                                style: const TextStyle(
                                                  color: Color(0xFFD32F2F),
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(4),
                                        child: LinearProgressIndicator(
                                          value: percentage / 100,
                                          backgroundColor: theme.brightness == Brightness.dark ? Colors.grey[800] : Colors.grey[200],
                                          color: isBudgetReached ? const Color(0xFFE53935) : color,
                                          minHeight: 6,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      '${AppStrings.currency}${entry.value.toStringAsFixed(0)}',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 16,
                                          color: isBudgetReached ? const Color(0xFFD32F2F) : textColor),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      category.hasBudget
                                          ? '${percentage.toStringAsFixed(1)}% • Max ₹${category.monthlyLimit!.toStringAsFixed(0)}'
                                          : '${percentage.toStringAsFixed(1)}%',
                                      style: TextStyle(
                                          color: isBudgetReached ? const Color(0xFFE53935) : Colors.grey[500],
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                    ],
                  );
                },
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (err, stack) => Text('Error: $err'),
              ),
              const SizedBox(height: 24),

              // Expense Heatmap
              Text('Monthly Expense Heatmap',
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: textColor)),
              const SizedBox(height: 16),
              const ExpenseHeatmap(),
              
              const SizedBox(height: 24),
              
              // Analytics Summary Cards
              Text('Spending Insights',
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: textColor)),
              const SizedBox(height: 16),
              _buildSummaryCards(ref, cardColor, textColor),
              
              const SizedBox(height: 40),
            ],
          ),
        ),
      ),
    );
  }

  void _showCategoryTransactions(BuildContext context, WidgetRef ref, CategoryModel category) {
    final expensesAsync = ref.watch(filteredExpensesProvider);
    final isDarkMode = ref.watch(themeProvider) == ThemeMode.dark;
    final cardColor = isDarkMode ? const Color(0xFF1E1E1E) : AppColors.cardBackground;
    final textColor = isDarkMode ? Colors.white : AppColors.textDark;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          height: MediaQuery.of(context).size.height * 0.6,
          decoration: BoxDecoration(
            color: isDarkMode ? const Color(0xFF121212) : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 5,
                  decoration: BoxDecoration(
                    color: Colors.grey.withOpacity(0.3),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: Color(int.parse(category.color.replaceAll('0x', ''), radix: 16)).withOpacity(0.15),
                    radius: 20,
                    child: Text(category.icon, style: const TextStyle(fontSize: 18)),
                  ),
                  const SizedBox(width: 12),
                  Text('${category.name} Expenses',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: textColor)),
                ],
              ),
              const SizedBox(height: 20),
              Expanded(
                child: expensesAsync.when(
                  data: (transactions) {
                    final categoryTransactions = transactions
                        .where((t) => t.categoryId == category.id)
                        .toList();
                    categoryTransactions.sort((a, b) => b.amount.compareTo(a.amount));

                    if (categoryTransactions.isEmpty) {
                      return const Center(child: Text('No expenses found for this category', style: TextStyle(color: Colors.grey)));
                    }

                    return ListView.builder(
                      itemCount: categoryTransactions.length,
                      itemBuilder: (context, index) {
                        final tx = categoryTransactions[index];
                        final formatter = DateFormat('MMM d, yyyy');
                        
                        return Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: cardColor,
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.02),
                                blurRadius: 8,
                                spreadRadius: 1,
                              )
                            ],
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    tx.merchant,
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                      color: textColor,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    formatter.format(tx.timestamp),
                                    style: TextStyle(
                                      color: Colors.grey[500],
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                '${AppStrings.currency}${tx.amount.toStringAsFixed(2)}',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16,
                                  color: AppColors.expense,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                  loading: () => const Center(child: CircularProgressIndicator()),
                  error: (e, _) => Center(child: Text('Error loading expenses: $e')),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildEmptyState(Color cardColor) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(40),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        children: [
          Icon(Icons.inbox_rounded, size: 60, color: Colors.grey[400]),
          const SizedBox(height: 16),
          const Text('No expenses found',
              style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey)),
          const SizedBox(height: 8),
          const Text('Try changing the time filter or add a transaction.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey)),
        ],
      ),
    );
  }

  Widget _buildTotalExpenseCard(double amount) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.expense, Color(0xFFE84343)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: AppColors.expense.withOpacity(0.3),
            blurRadius: 15,
            offset: const Offset(0, 8),
          )
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Total Expenses',
              style: TextStyle(
                  color: Colors.white70,
                  fontSize: 16,
                  fontWeight: FontWeight.w500)),
          const SizedBox(height: 8),
          Text(
            '${AppStrings.currency}${amount.toStringAsFixed(2)}',
            style: const TextStyle(
                color: Colors.white,
                fontSize: 36,
                fontWeight: FontWeight.bold,
                letterSpacing: -1),
          ),
        ],
      ),
    );
  }

  Widget _buildTimeFilters(BuildContext context, WidgetRef ref, Color textColor) {
    final currentFilter = ref.watch(timeFilterProvider);
    final customRange = ref.watch(customDateRangeProvider);
    final formatter = DateFormat('MMM d');

    String customText = 'Custom Date';
    if (currentFilter == TimeFilter.custom && customRange != null) {
      customText = '${formatter.format(customRange.start)} - ${formatter.format(customRange.end)}';
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(
        children: [
          _buildFilterChip('Today', currentFilter == TimeFilter.today, () {
            ref.read(timeFilterProvider.notifier).state = TimeFilter.today;
          }, textColor),
          const SizedBox(width: 12),
          _buildFilterChip('This Month', currentFilter == TimeFilter.month, () {
            ref.read(timeFilterProvider.notifier).state = TimeFilter.month;
          }, textColor),
          const SizedBox(width: 12),
          _buildFilterChip(customText, currentFilter == TimeFilter.custom, () async {
            final DateTimeRange? picked = await showDateRangePicker(
              context: context,
              initialDateRange: customRange ?? ref.read(dateRangeProvider),
              firstDate: DateTime(2000),
              lastDate: DateTime(2050),
              builder: (context, child) {
                return Theme(
                  data: Theme.of(context).copyWith(
                    colorScheme: const ColorScheme.light(
                      primary: AppColors.primary,
                      onPrimary: Colors.white,
                      onSurface: AppColors.textDark,
                    ),
                  ),
                  child: child!,
                );
              },
            );
            if (picked != null) {
              ref.read(customDateRangeProvider.notifier).state = picked;
              ref.read(timeFilterProvider.notifier).state = TimeFilter.custom;
            } else if (currentFilter != TimeFilter.custom) {
              // If they cancelled and weren't already on custom, do nothing
            }
          }, textColor),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String label, bool isSelected, VoidCallback onTap, Color textColor) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primary : Colors.grey.withOpacity(0.1),
          borderRadius: BorderRadius.circular(20),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: AppColors.primary.withOpacity(0.3),
                    blurRadius: 8,
                    offset: const Offset(0, 4),
                  )
                ]
              : [],
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? Colors.white : textColor,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
            fontSize: 14,
          ),
        ),
      ),
    );
  }

  Widget _buildSummaryCards(WidgetRef ref, Color cardColor, Color textColor) {
    final biggestExpenseAsync = ref.watch(biggestExpenseProvider);
    final mostSpendingCatAsync = ref.watch(mostSpendingCategoryProvider);
    final avgDailyAsync = ref.watch(averageDailySpendingProvider);
    final txCountAsync = ref.watch(transactionsCountProvider);

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(
        children: [
          _buildSmallSummaryCard(
            'Biggest Expense',
            biggestExpenseAsync.when(
                data: (v) => '${AppStrings.currency}${v.toStringAsFixed(0)}',
                loading: () => '...',
                error: (_, __) => 'Err'),
            Icons.trending_up,
            AppColors.expense,
            cardColor,
            textColor,
          ),
          const SizedBox(width: 12),
          _buildSmallSummaryCard(
            'Top Category',
            mostSpendingCatAsync.when(
                data: (v) => v?.key ?? 'None',
                loading: () => '...',
                error: (_, __) => 'Err'),
            Icons.category,
            AppColors.primary,
            cardColor,
            textColor,
          ),
          const SizedBox(width: 12),
          _buildSmallSummaryCard(
            'Avg Daily',
            avgDailyAsync.when(
                data: (v) => '${AppStrings.currency}${v.toStringAsFixed(0)}',
                loading: () => '...',
                error: (_, __) => 'Err'),
            Icons.calendar_today,
            Colors.orange,
            cardColor,
            textColor,
          ),
          const SizedBox(width: 12),
          _buildSmallSummaryCard(
            'Transactions',
            txCountAsync.when(
                data: (v) => '$v',
                loading: () => '...',
                error: (_, __) => 'Err'),
            Icons.receipt_long,
            Colors.blue,
            cardColor,
            textColor,
          ),
        ],
      ),
    );
  }

  Widget _buildSmallSummaryCard(
      String title, String value, IconData icon, Color iconColor, Color cardColor, Color textColor) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 10,
            spreadRadius: 1,
          )
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: iconColor, size: 24),
          const SizedBox(height: 12),
          Text(title,
              style: TextStyle(
                  color: Colors.grey[500],
                  fontSize: 12,
                  fontWeight: FontWeight.w500)),
          const SizedBox(height: 4),
          Text(value,
              style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: textColor),
              maxLines: 1,
              overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }

  List<PieChartSectionData> _generateSections(
      Map<String, double> data, double total, List<CategoryModel> categories) {
    return data.entries.map((entry) {
      final category = categories.firstWhere(
        (c) => c.name == entry.key,
        orElse: () => CategoryModel(id: 6, name: entry.key, icon: '📦', color: '0xFF9E9E9E')
      );
      final color = Color(int.parse(category.color.replaceAll('0x', ''), radix: 16));

      return PieChartSectionData(
        color: color,
        value: entry.value,
        title: '',
        radius: 36,
        badgeWidget: _Badge(
          category.icon,
          size: 28,
          color: color,
        ),
        badgePositionPercentageOffset: 1.1,
      );
    }).toList();
  }
}

class _Badge extends StatelessWidget {
  final String icon;
  final double size;
  final Color color;

  const _Badge(this.icon, {required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
              color: color.withOpacity(0.4),
              blurRadius: 4,
              offset: const Offset(0, 2)),
        ],
      ),
      child: Center(
        child: Text(
          icon,
          style: TextStyle(fontSize: size * 0.5),
        ),
      ),
    );
  }
}

