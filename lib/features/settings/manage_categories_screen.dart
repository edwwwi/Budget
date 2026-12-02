import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants.dart';
import '../../core/services/budget_service.dart';
import '../../providers/categories_provider.dart';
import '../../providers/transaction_provider.dart';
import '../../data/models/category_model.dart';
import 'edit_category_screen.dart';

class ManageCategoriesScreen extends ConsumerWidget {
  const ManageCategoriesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categories = ref.watch(categoriesProvider);
    final spendingMap = ref.watch(categoryMonthlySpendingProvider);
    final favoriteCount = categories.where((c) => c.isFavorite).length;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        title: Text(
          'Category Management & Budgets',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: colorScheme.onSurface,
            fontSize: 18,
          ),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: colorScheme.onSurface),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
            child: Text(
              'Set monthly spending limits for each category. You will receive real-time notifications when a limit is reached or exceeded.',
              style: TextStyle(color: colorScheme.onSurfaceVariant, fontSize: 13),
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
              itemCount: categories.length,
              itemBuilder: (context, index) {
                final category = categories[index];
                final spent = spendingMap[category.id] ?? 0.0;
                return _CategoryTile(
                  category: category,
                  spent: spent,
                  favoriteCount: favoriteCount,
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          Navigator.push(
            context,
            MaterialPageRoute(
                builder: (context) => const EditCategoryScreen(category: null)),
          );
        },
        backgroundColor: AppColors.primary,
        icon: const Icon(Icons.add),
        label: const Text('Add Category'),
      ),
    );
  }
}

class _CategoryTile extends ConsumerWidget {
  final CategoryModel category;
  final double spent;
  final int favoriteCount;

  const _CategoryTile({
    required this.category,
    required this.spent,
    required this.favoriteCount,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDarkMode = theme.brightness == Brightness.dark;
    final Color color = Color(int.parse(category.color.replaceAll('0x', ''), radix: 16));
    final budgetService = BudgetService();
    final bool hasBudget = category.hasBudget;
    final double limit = category.monthlyLimit ?? 0.0;

    // Progress and budget calculations
    double percentage = 0.0;
    double progress = 0.0;
    bool isWarning = false;
    bool isExceeded = false;

    if (hasBudget && limit > 0) {
      percentage = (spent / limit) * 100;
      progress = (spent / limit).clamp(0.0, 1.0);
      isExceeded = spent > limit;
      isWarning = percentage >= 75.0 && !isExceeded;
    }

    Color progressBarColor;
    if (isExceeded || percentage >= 100.0) {
      progressBarColor = const Color(0xFFE53935); // Red appearance
    } else if (isWarning) {
      progressBarColor = const Color(0xFFFF9800); // Warning appearance (amber/orange)
    } else {
      progressBarColor = const Color(0xFF4CAF50); // Normal appearance (green)
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: isExceeded
            ? Border.all(color: const Color(0xFFE53935).withValues(alpha: 0.4), width: 1.5)
            : null,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDarkMode ? 0.2 : 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          )
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(14.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Row: Category Icon, Name, Favorite & Actions
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: Text(category.icon, style: const TextStyle(fontSize: 22)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              category.name,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                                color: colorScheme.onSurface,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (isExceeded) ...[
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
                      if (hasBudget)
                        Text(
                          'Monthly Limit: ${budgetService.formatCurrency(limit)}',
                          style: TextStyle(fontSize: 12, color: colorScheme.onSurfaceVariant),
                        )
                      else
                        Text(
                          'No budget limit set',
                          style: TextStyle(
                            fontSize: 12,
                            color: colorScheme.onSurfaceVariant,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(
                    category.isFavorite ? Icons.star : Icons.star_border,
                    color: category.isFavorite ? Colors.amber : colorScheme.onSurfaceVariant,
                    size: 22,
                  ),
                  onPressed: () {
                    if (!category.isFavorite && favoriteCount >= 3) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('You can only select up to 3 favorites.')),
                      );
                      return;
                    }
                    ref.read(categoriesProvider.notifier).toggleFavorite(category);
                  },
                  tooltip: 'Quick Access',
                  visualDensity: VisualDensity.compact,
                ),
                if (!category.isDefault)
                  IconButton(
                    icon: const Icon(Icons.edit, color: Colors.blue, size: 20),
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (context) => EditCategoryScreen(category: category)),
                      );
                    },
                    visualDensity: VisualDensity.compact,
                  ),
                if (!category.isDefault)
                  IconButton(
                    icon: const Icon(Icons.delete_outline, color: AppColors.error, size: 20),
                    onPressed: () => _confirmDelete(context, ref),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),

            const SizedBox(height: 12),
            Divider(height: 1, color: theme.dividerColor),
            const SizedBox(height: 10),

            // Budget Progress Section
            if (hasBudget) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  RichText(
                    text: TextSpan(
                      text: budgetService.formatCurrency(spent),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: colorScheme.onSurface,
                      ),
                      children: [
                        TextSpan(
                          text: ' / ${budgetService.formatCurrency(limit)}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.normal,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    '${percentage.toStringAsFixed(1)}%',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: progressBarColor,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 7,
                  backgroundColor: colorScheme.surfaceContainerHighest,
                  valueColor: AlwaysStoppedAnimation<Color>(progressBarColor),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  if (!isExceeded && percentage < 100.0)
                    Text(
                      '${budgetService.formatCurrency(limit - spent)} remaining',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: isWarning
                            ? const Color(0xFFFF9800)
                            : colorScheme.onSurfaceVariant,
                      ),
                    )
                  else
                    const SizedBox.shrink(),
                  InkWell(
                    onTap: () => _showBudgetBottomSheet(context, ref),
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.edit_outlined, size: 13, color: AppColors.primary),
                          const SizedBox(width: 4),
                          const Text(
                            'Edit Limit',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ] else ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Spent: ${budgetService.formatCurrency(spent)} this month',
                    style: TextStyle(fontSize: 12, color: colorScheme.onSurfaceVariant),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _showBudgetBottomSheet(context, ref),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.primary,
                      side: const BorderSide(color: AppColors.primary),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    icon: const Icon(Icons.add_chart, size: 14),
                    label: const Text('Set Limit', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _showBudgetBottomSheet(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => _BudgetBottomSheet(category: category, spent: spent),
    );
  }

  void _confirmDelete(BuildContext context, WidgetRef ref) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Category?'),
        content: const Text(
            'Are you sure you want to delete this category? Any transactions using this category will remain safe.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('CANCEL'),
          ),
          TextButton(
            onPressed: () {
              ref.read(categoriesProvider.notifier).deleteCategory(category.id!);
              Navigator.pop(context);
            },
            child: const Text('DELETE', style: TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
  }
}

class _BudgetBottomSheet extends ConsumerStatefulWidget {
  final CategoryModel category;
  final double spent;

  const _BudgetBottomSheet({required this.category, required this.spent});

  @override
  ConsumerState<_BudgetBottomSheet> createState() => _BudgetBottomSheetState();
}

class _BudgetBottomSheetState extends ConsumerState<_BudgetBottomSheet> {
  late TextEditingController _limitController;
  final _formKey = GlobalKey<FormState>();

  final List<double> _quickPresets = [1000, 2000, 3000, 5000, 10000];

  @override
  void initState() {
    super.initState();
    final currentLimit = widget.category.monthlyLimit;
    _limitController = TextEditingController(
      text: (currentLimit != null && currentLimit > 0)
          ? currentLimit.toStringAsFixed(0)
          : '',
    );
  }

  @override
  void dispose() {
    _limitController.dispose();
    super.dispose();
  }

  void _saveBudget() {
    if (_formKey.currentState!.validate()) {
      final double? limit = double.tryParse(_limitController.text.trim());
      if (limit == null || limit <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter a valid monthly limit greater than 0')),
        );
        return;
      }

      ref.read(categoriesProvider.notifier).updateCategoryBudget(
            widget.category.id!,
            limit,
            true,
          );

      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${widget.category.icon} ${widget.category.name} monthly limit set to ₹${limit.toStringAsFixed(0)}',
          ),
        ),
      );
    }
  }

  void _removeBudget() {
    ref.read(categoriesProvider.notifier).updateCategoryBudget(
          widget.category.id!,
          null,
          false,
        );

    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Monthly limit removed for ${widget.category.icon} ${widget.category.name}',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final Color color = Color(int.parse(widget.category.color.replaceAll('0x', ''), radix: 16));
    final budgetService = BudgetService();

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
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Bottom Sheet Drag Handle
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

              // Category Header
              Row(
                children: [
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: Text(widget.category.icon, style: const TextStyle(fontSize: 26)),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${widget.category.name} Budget',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        Text(
                          'Current month spent: ${budgetService.formatCurrency(widget.spent)}',
                          style: TextStyle(fontSize: 12, color: colorScheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close, color: colorScheme.onSurfaceVariant),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),

              const SizedBox(height: 20),

              Text(
                'Monthly Spending Limit',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                  color: colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: 8),

              TextFormField(
                controller: _limitController,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: colorScheme.onSurface,
                ),
                decoration: InputDecoration(
                  prefixText: '₹ ',
                  prefixStyle: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: colorScheme.onSurface,
                  ),
                  hintText: 'e.g. 3000',
                  filled: true,
                  fillColor: colorScheme.surfaceContainerHighest,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: colorScheme.outlineVariant),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: colorScheme.outlineVariant),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: const BorderSide(color: AppColors.primary, width: 2),
                  ),
                ),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Please enter a limit amount';
                  }
                  final parsed = double.tryParse(val.trim());
                  if (parsed == null || parsed <= 0) {
                    return 'Enter a valid amount greater than 0';
                  }
                  return null;
                },
              ),

              const SizedBox(height: 14),

              // Quick Preset Chips
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _quickPresets.map((preset) {
                  return ActionChip(
                    label: Text(
                      '₹${preset.toStringAsFixed(0)}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    backgroundColor: colorScheme.surfaceContainerHighest,
                    side: BorderSide(color: colorScheme.outlineVariant),
                    onPressed: () {
                      setState(() {
                        _limitController.text = preset.toStringAsFixed(0);
                      });
                    },
                  );
                }).toList(),
              ),

              const SizedBox(height: 24),

              // Save / Update Button
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    elevation: 0,
                  ),
                  onPressed: _saveBudget,
                  child: Text(
                    widget.category.hasBudget ? 'Update Limit' : 'Save Limit',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ),

              // Remove Limit Button (if already has budget)
              if (widget.category.hasBudget) ...[
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.error,
                    ),
                    onPressed: _removeBudget,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text(
                      'Disable / Remove Limit',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
