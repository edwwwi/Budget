import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/transaction_provider.dart';
import '../../providers/categories_provider.dart';
import '../../data/models/category_model.dart';
import '../../core/constants.dart';
import '../../core/theme.dart';
import '../history/history_page.dart';
import '../settings/app_restrictions_screen.dart';
import '../../widgets/animated_money_text.dart';
import '../../widgets/expense_heatmap.dart';
import '../../widgets/monthly_expense_trend_chart.dart';

class InsightsPage extends ConsumerStatefulWidget {
  const InsightsPage({super.key});

  @override
  ConsumerState<InsightsPage> createState() => _InsightsPageState();
}

class _InsightsPageState extends ConsumerState<InsightsPage>
    with WidgetsBindingObserver {
  String? _selectedCategoryName;
  bool _wasPaused = false;
  bool _smsPermissionMissing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkSmsPermission();
  }

  Future<void> _checkSmsPermission() async {
    try {
      final status = await Permission.sms.status;
      if (mounted && _smsPermissionMissing != !status.isGranted) {
        setState(() {
          _smsPermissionMissing = !status.isGranted;
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _wasPaused = true;
    } else if (state == AppLifecycleState.resumed) {
      // Re-check SMS permission even after inline system permission dialogs
      _checkSmsPermission();
      if (_wasPaused) {
        _wasPaused = false;
        if (mounted && ref.read(mainTabIndexProvider) == 0) {
          _reloadDashboard();
        }
      }
    }
  }

  Future<void> _reloadDashboard() async {
    await ref.read(transactionListProvider.notifier).refresh();
    await ref.read(categoriesProvider.notifier).refresh();
    if (mounted) {
      ref.read(dashboardReloadNonceProvider.notifier).state++;
    }
  }

  @override
  Widget build(BuildContext context) {
    final breakdownAsync = ref.watch(categoryBreakdownProvider);
    final totalExpenseAsync = ref.watch(totalExpenseProvider);
    final uncategorizedAsync = ref.watch(uncategorizedTransactionsProvider);
    final categories = ref.watch(categoriesProvider);
    final isDarkMode = ref.watch(themeProvider) == ThemeMode.dark;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textColor = colorScheme.onSurface;
    final cardColor = theme.cardColor;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: Text(
          'Trackit',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 22,
            letterSpacing: -0.3,
            color: textColor,
          ),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        actions: [
          IconButton(
            icon: Icon(
              isDarkMode ? Icons.light_mode : Icons.dark_mode,
              color: textColor,
            ),
            tooltip:
                isDarkMode ? 'Switch to Light Mode' : 'Switch to Dark Mode',
            onPressed: () {
              ref.read(themeProvider.notifier).toggleTheme();
            },
          )
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _reloadDashboard,
        color: AppColors.primary,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: ClampingScrollPhysics(),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_smsPermissionMissing)
                  GestureDetector(
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const AppRestrictionsScreen(),
                        ),
                      );
                      _checkSmsPermission();
                    },
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 16),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE53935)
                            .withValues(alpha: isDarkMode ? 0.2 : 0.1),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: const Color(0xFFE53935).withValues(alpha: 0.45),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.sms_failed_outlined,
                            color: Color(0xFFE53935),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'SMS Auto-Tracking Disabled\nTap to enable SMS & lift Android restrictions',
                              style: TextStyle(
                                color: textColor,
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right,
                            color: Color(0xFFE53935),
                          ),
                        ],
                      ),
                    ),
                  ),

                // Uncategorized Banner
                uncategorizedAsync.when(
                  data: (list) {
                    if (list.isEmpty) return const SizedBox.shrink();
                    return GestureDetector(
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => const HistoryPage(
                                initialFilter: 'Uncategorized'),
                          ),
                        );
                      },
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 20),
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: isDarkMode
                              ? Colors.amber.shade900.withValues(alpha: 0.28)
                              : Colors.amber.shade100,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isDarkMode
                                ? Colors.amber.shade600.withValues(alpha: 0.6)
                                : Colors.amber.shade300,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              color: isDarkMode
                                  ? Colors.amber.shade300
                                  : Colors.amber.shade800,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                '${list.length} Expenses Need Categorization\nReview Now',
                                style: TextStyle(
                                  color: isDarkMode
                                      ? Colors.amber.shade200
                                      : Colors.amber.shade900,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.chevron_right,
                              color: isDarkMode
                                  ? Colors.amber.shade300
                                  : Colors.amber.shade800,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                  loading: () => const SizedBox.shrink(),
                  error: (_, __) => const SizedBox.shrink(),
                ),

                // Centered & Bold Total Expense Card with Money-Counting Animation
                totalExpenseAsync.when(
                  data: (amount) => _buildTotalExpenseCard(amount),
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, s) => Text('Error: $e'),
                ),
                const SizedBox(height: 20),

                // Time Filters
                _buildTimeFilters(context, ref, textColor, isDarkMode),
                const SizedBox(height: 24),

                Text(
                  'Category Breakdown',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 16),

                // Interactive Donut Chart & Category Breakdown Bars
                breakdownAsync.when(
                  data: (data) {
                    if (data.isEmpty) {
                      return _buildEmptyState(cardColor, colorScheme);
                    }

                    final double totalExpense =
                        data.values.fold(0.0, (sum, item) => sum + item);
                    final monthlySpending =
                        ref.watch(categoryMonthlySpendingProvider);

                    final String? activeSelection =
                        (_selectedCategoryName != null &&
                                data.containsKey(_selectedCategoryName))
                            ? _selectedCategoryName
                            : null;

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Interactive Pie Chart + Responsive Category Detail Panel
                        _buildInteractivePieCard(
                          context: context,
                          data: data,
                          totalExpense: totalExpense,
                          categories: categories,
                          activeSelection: activeSelection,
                          cardColor: cardColor,
                          colorScheme: colorScheme,
                          isDarkMode: isDarkMode,
                        ),
                        const SizedBox(height: 24),

                        // Category Breakdown Bars with Percentages & Caution Symbol
                        ...data.entries.map((entry) {
                          final double percentage = totalExpense > 0
                              ? (entry.value / totalExpense * 100)
                              : 0.0;
                          final category = categories.firstWhere(
                            (c) => c.name == entry.key,
                            orElse: () => CategoryModel(
                              id: 6,
                              name: entry.key,
                              icon: '📦',
                              color: '0xFF9E9E9E',
                            ),
                          );
                          final color = Color(
                            int.parse(
                              category.color.replaceAll('0x', ''),
                              radix: 16,
                            ),
                          );
                          final double monthSpent =
                              monthlySpending[category.id] ?? entry.value;
                          final bool isBudgetReached = category.hasBudget &&
                              (entry.value >= category.monthlyLimit! ||
                                  monthSpent >= category.monthlyLimit!);
                          final bool isBudgetExceeded = category.hasBudget &&
                              (monthSpent > category.monthlyLimit!);
                          final bool isSelected = activeSelection == entry.key;

                          final Color itemBgColor = isBudgetReached
                              ? (isDarkMode
                                  ? Color.alphaBlend(
                                      const Color(0xFFE53935)
                                          .withValues(alpha: 0.22),
                                      cardColor,
                                    )
                                  : Color.alphaBlend(
                                      const Color(0xFFE53935)
                                          .withValues(alpha: 0.12),
                                      cardColor,
                                    ))
                              : (isSelected
                                  ? Color.alphaBlend(
                                      color.withValues(
                                          alpha: isDarkMode ? 0.16 : 0.07),
                                      cardColor,
                                    )
                                  : cardColor);

                          Border? cardBorder;
                          if (isSelected) {
                            cardBorder = Border.all(
                              color: color,
                              width: 1.8,
                            );
                          } else if (isBudgetReached) {
                            cardBorder = Border.all(
                              color: const Color(0xFFE53935)
                                  .withValues(alpha: 0.40),
                              width: 1.5,
                            );
                          }

                          return GestureDetector(
                            onTap: () {
                              setState(() {
                                _selectedCategoryName =
                                    isSelected ? null : entry.key;
                              });
                            },
                            onLongPress: () => _showCategoryTransactions(
                                context, ref, category),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
                              margin: const EdgeInsets.only(bottom: 12),
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: itemBgColor,
                                borderRadius: BorderRadius.circular(20),
                                border: cardBorder,
                                boxShadow: [
                                  BoxShadow(
                                    color: isBudgetReached
                                        ? const Color(0xFFE53935)
                                            .withValues(alpha: 0.06)
                                        : Colors.black.withValues(
                                            alpha: isDarkMode ? 0.2 : 0.02),
                                    blurRadius: 8,
                                    spreadRadius: 1,
                                  )
                                ],
                              ),
                              child: Row(
                                children: [
                                  CircleAvatar(
                                    backgroundColor: isBudgetReached
                                        ? const Color(0xFFE53935)
                                            .withValues(alpha: 0.2)
                                        : color.withValues(alpha: 0.15),
                                    radius: 24,
                                    child: Text(
                                      category.icon,
                                      style: const TextStyle(fontSize: 20),
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                entry.key,
                                                style: TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 16,
                                                  color: textColor,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            if (isBudgetExceeded) ...[
                                              const SizedBox(width: 6),
                                              const Tooltip(
                                                message: 'Budget exceeded',
                                                child: Icon(
                                                  Icons.warning_rounded,
                                                  size: 18,
                                                  color: Color(0xFFE53935),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 8),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: ClipRRect(
                                                borderRadius:
                                                    BorderRadius.circular(4),
                                                child: LinearProgressIndicator(
                                                  value: (percentage / 100)
                                                      .clamp(0.0, 1.0),
                                                  backgroundColor: isDarkMode
                                                      ? Colors.grey[800]
                                                      : Colors.grey[200],
                                                  color: isBudgetReached
                                                      ? const Color(0xFFE53935)
                                                      : color,
                                                  minHeight: 7,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              '${percentage.toStringAsFixed(1)}%',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.bold,
                                                color: isBudgetReached
                                                    ? const Color(0xFFE53935)
                                                    : colorScheme
                                                        .onSurfaceVariant,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        '${AppStrings.currency}${entry.value.toStringAsFixed(0)}',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 16,
                                          color: isBudgetReached
                                              ? const Color(0xFFD32F2F)
                                              : textColor,
                                        ),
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
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (err, stack) => Text('Error: $err'),
                ),
                const SizedBox(height: 24),

                // Expense Heatmap
                Text(
                  'Monthly Expense Heatmap',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 16),
                const ExpenseHeatmap(),

                const SizedBox(height: 24),

                // Monthly Expense Trend Line Graph (with Category Dropdown)
                Text(
                  'Monthly Expense Trend',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 16),
                const MonthlyExpenseTrendChart(),

                const SizedBox(height: 24),

                // Analytics Summary Cards
                Text(
                  'Spending Insights',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 16),
                _buildSummaryCards(ref, cardColor, textColor, isDarkMode),

                const SizedBox(height: 40),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildInteractivePieCard({
    required BuildContext context,
    required Map<String, double> data,
    required double totalExpense,
    required List<CategoryModel> categories,
    required String? activeSelection,
    required Color cardColor,
    required ColorScheme colorScheme,
    required bool isDarkMode,
  }) {
    final bool hasSelection = activeSelection != null;
    final CategoryModel? selectedCat = hasSelection
        ? categories.firstWhere(
            (c) => c.name == activeSelection,
            orElse: () => CategoryModel(
              id: 6,
              name: activeSelection,
              icon: '📦',
              color: '0xFF9E9E9E',
            ),
          )
        : null;
    final double selectedAmount =
        hasSelection ? (data[activeSelection] ?? 0.0) : 0.0;
    final double selectedPct = (hasSelection && totalExpense > 0)
        ? (selectedAmount / totalExpense * 100)
        : 0.0;

    return AnimatedSize(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 14),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDarkMode ? 0.22 : 0.03),
              blurRadius: 10,
              spreadRadius: 2,
            )
          ],
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final bool useSideBySide =
                hasSelection && constraints.maxWidth >= 275;

            final Widget chartWidget = SizedBox(
              height: hasSelection ? (useSideBySide ? 168 : 196) : 204,
              child: PieChart(
                PieChartData(
                  sectionsSpace: 2,
                  centerSpaceRadius: hasSelection && useSideBySide ? 22 : 44,
                  pieTouchData: PieTouchData(
                    touchCallback: (FlTouchEvent event, pieTouchResponse) {
                      if (event is FlTapUpEvent &&
                          pieTouchResponse?.touchedSection != null) {
                        final idx = pieTouchResponse!
                            .touchedSection!.touchedSectionIndex;
                        final keys = data.keys.toList();
                        if (idx >= 0 && idx < keys.length) {
                          setState(() {
                            final tapped = keys[idx];
                            _selectedCategoryName =
                                (_selectedCategoryName == tapped)
                                    ? null
                                    : tapped;
                          });
                        }
                      }
                    },
                  ),
                  sections: _generateSections(
                    data: data,
                    total: totalExpense,
                    categories: categories,
                    selectedCategoryName: activeSelection,
                    compact: hasSelection && useSideBySide,
                    borderColor: cardColor,
                  ),
                ),
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutCubic,
              ),
            );

            if (!hasSelection || selectedCat == null) {
              return chartWidget;
            }

            final catColor = Color(
              int.parse(selectedCat.color.replaceAll('0x', ''), radix: 16),
            );

            final Widget detailsPanel = AnimatedSwitcher(
              duration: const Duration(milliseconds: 280),
              child: Container(
                key: ValueKey('detail_${selectedCat.name}'),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHighest
                      .withValues(alpha: isDarkMode ? 0.65 : 0.55),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: catColor.withValues(alpha: 0.4),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Text(
                                selectedCat.icon,
                                style: const TextStyle(fontSize: 18),
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  selectedCat.name,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                    color: colorScheme.onSurface,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                        GestureDetector(
                          onTap: () {
                            setState(() {
                              _selectedCategoryName = null;
                            });
                          },
                          child: Icon(
                            Icons.close_rounded,
                            size: 18,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    AnimatedMoneyText(
                      amount: selectedAmount,
                      selectionKey:
                          'selected_${selectedCat.name}_${ref.watch(dashboardReloadNonceProvider)}',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: colorScheme.onSurface,
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Total amount spent',
                      style: TextStyle(
                        fontSize: 11,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: catColor.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${selectedPct.toStringAsFixed(1)}% of total',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: catColor,
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: () => _showCategoryTransactions(
                            context,
                            ref,
                            selectedCat,
                          ),
                          borderRadius: BorderRadius.circular(8),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 2,
                            ),
                            child: Text(
                              'Details ›',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );

            if (useSideBySide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 350),
                    curve: Curves.easeOutCubic,
                    width: constraints.maxWidth * 0.47,
                    child: chartWidget,
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: detailsPanel),
                ],
              );
            }

            return Column(
              children: [
                chartWidget,
                const SizedBox(height: 14),
                SizedBox(width: double.infinity, child: detailsPanel),
              ],
            );
          },
        ),
      ),
    );
  }

  void _showCategoryTransactions(
      BuildContext context, WidgetRef ref, CategoryModel category) {
    final expensesAsync = ref.watch(filteredExpensesProvider);
    final isDarkMode = ref.watch(themeProvider) == ThemeMode.dark;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final cardColor = theme.cardColor;
    final textColor = colorScheme.onSurface;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          height: MediaQuery.of(context).size.height * 0.6,
          decoration: BoxDecoration(
            color: theme.scaffoldBackgroundColor,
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
                    color: colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  CircleAvatar(
                    backgroundColor: Color(
                      int.parse(category.color.replaceAll('0x', ''), radix: 16),
                    ).withValues(alpha: 0.15),
                    radius: 20,
                    child: Text(
                      category.icon,
                      style: const TextStyle(fontSize: 18),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '${category.name} Expenses',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: textColor,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Expanded(
                child: expensesAsync.when(
                  data: (transactions) {
                    final categoryTransactions = transactions
                        .where((t) => t.categoryId == category.id)
                        .toList();
                    categoryTransactions
                        .sort((a, b) => b.amount.compareTo(a.amount));

                    if (categoryTransactions.isEmpty) {
                      return Center(
                        child: Text(
                          'No expenses found for this category',
                          style: TextStyle(color: colorScheme.onSurfaceVariant),
                        ),
                      );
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
                                color: Colors.black
                                    .withValues(alpha: isDarkMode ? 0.2 : 0.02),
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
                                      color: colorScheme.onSurfaceVariant,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                              Text(
                                '${AppStrings.currency}${tx.amount.toStringAsFixed(2)}',
                                style: const TextStyle(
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
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) =>
                      Center(child: Text('Error loading expenses: $e')),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildEmptyState(Color cardColor, ColorScheme colorScheme) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(40),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        children: [
          Icon(
            Icons.inbox_rounded,
            size: 60,
            color: colorScheme.onSurfaceVariant.withValues(alpha: 0.45),
          ),
          const SizedBox(height: 16),
          Text(
            'No expenses found',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Try changing the time filter or add a transaction.',
            textAlign: TextAlign.center,
            style: TextStyle(color: colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _buildTotalExpenseCard(double amount) {
    final currentFilter = ref.watch(timeFilterProvider);
    final reloadNonce = ref.watch(dashboardReloadNonceProvider);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 24),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.expense, Color(0xFFE84343)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: AppColors.expense.withValues(alpha: 0.28),
            blurRadius: 16,
            offset: const Offset(0, 6),
          )
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            'TOTAL EXPENSE',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.82),
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: AnimatedMoneyText(
              amount: amount,
              showDecimalsIfAny: false,
              selectionKey:
                  'dashboard_total_${currentFilter.name}_$reloadNonce',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 44,
                fontWeight: FontWeight.w900,
                letterSpacing: -1.0,
                height: 1.08,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimeFilters(
    BuildContext context,
    WidgetRef ref,
    Color textColor,
    bool isDarkMode,
  ) {
    final currentFilter = ref.watch(timeFilterProvider);
    final customRange = ref.watch(customDateRangeProvider);
    final formatter = DateFormat('MMM d');

    String customText = 'Custom Date';
    if (currentFilter == TimeFilter.custom && customRange != null) {
      customText =
          '${formatter.format(customRange.start)} - ${formatter.format(customRange.end)}';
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
          _buildFilterChip(customText, currentFilter == TimeFilter.custom,
              () async {
            final DateTimeRange? picked = await showDateRangePicker(
              context: context,
              initialDateRange: customRange ?? ref.read(dateRangeProvider),
              firstDate: DateTime(2000),
              lastDate: DateTime(2050),
              builder: (context, child) {
                return Theme(
                  data: isDarkMode ? AppTheme.darkTheme : AppTheme.lightTheme,
                  child: child!,
                );
              },
            );
            if (picked != null) {
              ref.read(customDateRangeProvider.notifier).state = picked;
              ref.read(timeFilterProvider.notifier).state = TimeFilter.custom;
            }
          }, textColor),
        ],
      ),
    );
  }

  Widget _buildFilterChip(
    String label,
    bool isSelected,
    VoidCallback onTap,
    Color textColor,
  ) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected
              ? AppColors.primary
              : Colors.grey.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(20),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.3),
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

  Widget _buildSummaryCards(
    WidgetRef ref,
    Color cardColor,
    Color textColor,
    bool isDarkMode,
  ) {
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
              error: (_, __) => 'Err',
            ),
            Icons.trending_up,
            AppColors.expense,
            cardColor,
            textColor,
            isDarkMode,
          ),
          const SizedBox(width: 12),
          _buildSmallSummaryCard(
            'Top Category',
            mostSpendingCatAsync.when(
              data: (v) => v?.key ?? 'None',
              loading: () => '...',
              error: (_, __) => 'Err',
            ),
            Icons.category,
            AppColors.primary,
            cardColor,
            textColor,
            isDarkMode,
          ),
          const SizedBox(width: 12),
          _buildSmallSummaryCard(
            'Avg Daily',
            avgDailyAsync.when(
              data: (v) => '${AppStrings.currency}${v.toStringAsFixed(0)}',
              loading: () => '...',
              error: (_, __) => 'Err',
            ),
            Icons.calendar_today,
            Colors.orange,
            cardColor,
            textColor,
            isDarkMode,
          ),
          const SizedBox(width: 12),
          _buildSmallSummaryCard(
            'Transactions',
            txCountAsync.when(
              data: (v) => '$v',
              loading: () => '...',
              error: (_, __) => 'Err',
            ),
            Icons.receipt_long,
            Colors.blue,
            cardColor,
            textColor,
            isDarkMode,
          ),
        ],
      ),
    );
  }

  Widget _buildSmallSummaryCard(
    String title,
    String value,
    IconData icon,
    Color iconColor,
    Color cardColor,
    Color textColor,
    bool isDarkMode,
  ) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDarkMode ? 0.2 : 0.02),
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
          Text(
            title,
            style: TextStyle(
              color: Colors.grey[500],
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: textColor,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }

  List<PieChartSectionData> _generateSections({
    required Map<String, double> data,
    required double total,
    required List<CategoryModel> categories,
    required String? selectedCategoryName,
    required bool compact,
    required Color borderColor,
  }) {
    final bool hasSelection = selectedCategoryName != null;

    return data.entries.map((entry) {
      final category = categories.firstWhere(
        (c) => c.name == entry.key,
        orElse: () => CategoryModel(
          id: 6,
          name: entry.key,
          icon: '📦',
          color: '0xFF9E9E9E',
        ),
      );
      final baseColor = Color(
        int.parse(category.color.replaceAll('0x', ''), radix: 16),
      );
      final bool isSelected = entry.key == selectedCategoryName;
      final Color sliceColor = (!hasSelection || isSelected)
          ? baseColor
          : baseColor.withValues(alpha: 0.45);

      final double radius = hasSelection
          ? (isSelected ? (compact ? 35 : 46) : (compact ? 24 : 30))
          : 36;

      return PieChartSectionData(
        color: sliceColor,
        value: entry.value,
        title: '',
        radius: radius,
        borderSide: isSelected
            ? BorderSide(color: borderColor, width: 2.5)
            : BorderSide.none,
        badgeWidget: compact && !isSelected
            ? null
            : _Badge(
                category.icon,
                size: compact ? 24 : (isSelected ? 30 : 26),
                color: baseColor,
              ),
        badgePositionPercentageOffset:
            compact ? 0.98 : (isSelected ? 1.12 : 1.1),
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
            color: color.withValues(alpha: 0.4),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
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
