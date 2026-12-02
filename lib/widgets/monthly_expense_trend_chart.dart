import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../core/constants.dart';
import '../data/models/category_model.dart';
import '../data/models/transaction_model.dart';
import '../providers/categories_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/transaction_provider.dart';

class MonthlyPoint {
  final DateTime month;
  final double amount;

  const MonthlyPoint({required this.month, required this.amount});
}

/// Computes chronological monthly expense totals starting from the user's earliest
/// transaction month up to the current month (without inventing data before usage began).
List<MonthlyPoint> computeMonthlyTrendSeries({
  required List<TransactionModel> transactions,
  int? categoryId,
  DateTime? referenceNow,
}) {
  final now = referenceNow ?? DateTime.now();
  final currentMonth = DateTime(now.year, now.month, 1);

  final expenses = transactions.where((t) {
    if (t.type != 'DEBIT' || !t.isCategorized) return false;
    if (t.timestamp.isAfter(DateTime(now.year, now.month + 1, 0, 23, 59, 59))) {
      return false;
    }
    return true;
  }).toList();

  if (expenses.isEmpty) {
    return const [];
  }

  // Start from the earliest month the user has transaction history in TRACKit.
  DateTime earliestMonth = currentMonth;
  for (final t in expenses) {
    final m = DateTime(t.timestamp.year, t.timestamp.month, 1);
    if (m.isBefore(earliestMonth)) {
      earliestMonth = m;
    }
  }

  final Map<String, double> totalsByKey = {};
  for (final t in expenses) {
    if (categoryId != null && t.categoryId != categoryId) continue;
    final key =
        '${t.timestamp.year}-${t.timestamp.month.toString().padLeft(2, '0')}';
    totalsByKey[key] = (totalsByKey[key] ?? 0.0) + t.amount;
  }

  final List<MonthlyPoint> series = [];
  DateTime cursor = earliestMonth;
  while (!cursor.isAfter(currentMonth)) {
    final key = '${cursor.year}-${cursor.month.toString().padLeft(2, '0')}';
    series.add(MonthlyPoint(month: cursor, amount: totalsByKey[key] ?? 0.0));
    cursor = DateTime(cursor.year, cursor.month + 1, 1);
  }
  return series;
}

class MonthlyExpenseTrendChart extends ConsumerStatefulWidget {
  const MonthlyExpenseTrendChart({super.key});

  @override
  ConsumerState<MonthlyExpenseTrendChart> createState() =>
      _MonthlyExpenseTrendChartState();
}

class _MonthlyExpenseTrendChartState
    extends ConsumerState<MonthlyExpenseTrendChart>
    with SingleTickerProviderStateMixin {
  int? _selectedCategoryId; // null => Total Expenses
  int _windowOffsetFromLatest = 0; // 0 = latest 6 months
  int? _touchedIndex;
  AnimationController? _drawController;
  Animation<double>? _drawAnimation;
  String _lastSeriesSignature = '';
  bool _hasPlayedOnce = false;

  static const Color _lineRed = Color(0xFFE53935);
  static final NumberFormat _inrFormat = NumberFormat('#,##,##0', 'en_IN');

  @override
  void initState() {
    super.initState();
    _ensureDrawController();
  }

  void _ensureDrawController() {
    if (_drawController != null && _drawAnimation != null) return;
    _drawController ??= AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    _drawAnimation ??= CurvedAnimation(
      parent: _drawController!,
      curve: const Cubic(0.16, 1.0, 0.30, 1.0),
    );
  }

  @override
  void dispose() {
    _drawController?.dispose();
    super.dispose();
  }

  void _triggerDrawAnimationIfNeeded(String signature) {
    _ensureDrawController();
    if (signature == _lastSeriesSignature && _hasPlayedOnce) {
      return;
    }
    _lastSeriesSignature = signature;
    _hasPlayedOnce = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _drawController?.forward(from: 0.0);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    _ensureDrawController();
    final transactionsAsync = ref.watch(transactionListProvider);
    final categories = ref.watch(categoriesProvider);
    final reloadNonce = ref.watch(dashboardReloadNonceProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDarkMode = theme.brightness == Brightness.dark;

    // Gracefully handle deleted category by resetting to Total Expenses
    if (_selectedCategoryId != null &&
        !categories.any((c) => c.id == _selectedCategoryId)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _selectedCategoryId = null;
          });
        }
      });
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDarkMode ? 0.22 : 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          )
        ],
      ),
      child: transactionsAsync.when(
        data: (transactions) {
          final allSeries = computeMonthlyTrendSeries(
            transactions: transactions,
            categoryId: _selectedCategoryId,
          );

          if (allSeries.isEmpty) {
            return _buildEmptyTrend(colorScheme, categories);
          }

          const int windowSize = 6;
          final int totalMonths = allSeries.length;
          final int maxOffset = math.max(0, totalMonths - windowSize);
          final int safeOffset = _windowOffsetFromLatest.clamp(0, maxOffset);
          final int endIdx = totalMonths - safeOffset;
          final int startIdx = math.max(0, endIdx - windowSize);
          final List<MonthlyPoint> visibleSeries =
              allSeries.sublist(startIdx, endIdx);

          final String signature =
              '$reloadNonce:$_selectedCategoryId:$startIdx:$endIdx:${visibleSeries.map((e) => e.amount.toStringAsFixed(0)).join(',')}';
          _triggerDrawAnimationIfNeeded(signature);

          final bool canGoOlder = startIdx > 0;
          final bool canGoNewer = safeOffset > 0;

          final double periodTotal =
              visibleSeries.fold(0.0, (s, p) => s + p.amount);

          final selectedCategoryName = _selectedCategoryId == null
              ? 'Total Expenses'
              : categories
                  .firstWhere(
                    (c) => c.id == _selectedCategoryId,
                    orElse: () => CategoryModel(
                      id: 6,
                      name: 'Other',
                      icon: '📦',
                      color: '0xFF9E9E9E',
                    ),
                  )
                  .name;

          final String rangeLabel = visibleSeries.length == 1
              ? DateFormat('MMM yyyy').format(visibleSeries.first.month)
              : '${DateFormat('MMM').format(visibleSeries.first.month)} – ${DateFormat('MMM yyyy').format(visibleSeries.last.month)}';

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top header: summary + optional historical period navigation
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$selectedCategoryName ($rangeLabel)',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${AppStrings.currency}${_inrFormat.format(periodTotal.round())}',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: colorScheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (totalMonths > windowSize)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.chevron_left, size: 20),
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Previous months',
                          color: canGoOlder
                              ? colorScheme.onSurface
                              : colorScheme.onSurfaceVariant
                                  .withValues(alpha: 0.3),
                          onPressed: canGoOlder
                              ? () {
                                  setState(() {
                                    _touchedIndex = null;
                                    _windowOffsetFromLatest =
                                        (safeOffset + 1).clamp(0, maxOffset);
                                  });
                                }
                              : null,
                        ),
                        IconButton(
                          icon: const Icon(Icons.chevron_right, size: 20),
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Newer months',
                          color: canGoNewer
                              ? colorScheme.onSurface
                              : colorScheme.onSurfaceVariant
                                  .withValues(alpha: 0.3),
                          onPressed: canGoNewer
                              ? () {
                                  setState(() {
                                    _touchedIndex = null;
                                    _windowOffsetFromLatest =
                                        (safeOffset - 1).clamp(0, maxOffset);
                                  });
                                }
                              : null,
                        ),
                      ],
                    ),
                ],
              ),

              // Touched point readout (if active)
              if (_touchedIndex != null &&
                  _touchedIndex! >= 0 &&
                  _touchedIndex! < visibleSeries.length) ...[
                const SizedBox(height: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: _lineRed.withValues(alpha: isDarkMode ? 0.2 : 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '${DateFormat('MMMM yyyy').format(visibleSeries[_touchedIndex!].month)}: ${AppStrings.currency}${_inrFormat.format(visibleSeries[_touchedIndex!].amount.round())}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: isDarkMode
                          ? const Color(0xFFFF8A80)
                          : const Color(0xFFC62828),
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 16),

              // Animated Line Chart
              SizedBox(
                height: 200,
                width: double.infinity,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (details) => _updateTouch(
                        details.localPosition,
                        constraints.maxWidth,
                        visibleSeries.length,
                      ),
                      onHorizontalDragUpdate: (details) => _updateTouch(
                        details.localPosition,
                        constraints.maxWidth,
                        visibleSeries.length,
                      ),
                      child: AnimatedBuilder(
                        animation: _drawAnimation!,
                        builder: (context, _) {
                          return CustomPaint(
                            size: Size(constraints.maxWidth, 200),
                            painter: _MonthlyLineChartPainter(
                              points: visibleSeries,
                              progress: _drawAnimation!.value,
                              lineColor: _lineRed,
                              textColor: colorScheme.onSurfaceVariant,
                              gridColor: colorScheme.outlineVariant
                                  .withValues(alpha: isDarkMode ? 0.35 : 0.55),
                              cardBgColor: theme.cardColor,
                              touchedIndex: _touchedIndex,
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),
              ),

              const SizedBox(height: 12),

              // Bottom-Right Category Filter Dropdown
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  _buildCategoryDropdown(context, categories, colorScheme),
                ],
              ),
            ],
          );
        },
        loading: () => const SizedBox(
          height: 220,
          child: Center(child: CircularProgressIndicator()),
        ),
        error: (err, _) => Padding(
          padding: const EdgeInsets.all(16.0),
          child: Text('Error loading monthly trends: $err'),
        ),
      ),
    );
  }

  void _updateTouch(Offset localPos, double totalWidth, int count) {
    if (count <= 0) return;
    const double leftPad = 48.0;
    const double rightPad = 14.0;
    final double plotWidth = math.max(1.0, totalWidth - leftPad - rightPad);

    int closestIdx = 0;
    if (count > 1) {
      final double relX = (localPos.dx - leftPad).clamp(0.0, plotWidth);
      closestIdx = ((relX / plotWidth) * (count - 1)).round().clamp(0, count - 1);
    }

    if (_touchedIndex != closestIdx) {
      setState(() {
        _touchedIndex = closestIdx;
      });
    }
  }

  Widget _buildCategoryDropdown(
    BuildContext context,
    List<CategoryModel> categories,
    ColorScheme colorScheme,
  ) {
    final int? effectiveValue =
        (_selectedCategoryId != null &&
                categories.any((c) => c.id == _selectedCategoryId))
            ? _selectedCategoryId
            : null;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int?>(
          value: effectiveValue,
          isDense: true,
          dropdownColor: Theme.of(context).cardColor,
          icon: Icon(
            Icons.keyboard_arrow_down_rounded,
            size: 18,
            color: colorScheme.onSurfaceVariant,
          ),
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurface,
          ),
          items: [
            const DropdownMenuItem<int?>(
              value: null,
              child: Text('Total Expenses'),
            ),
            ...categories.map(
              (cat) => DropdownMenuItem<int?>(
                value: cat.id,
                child: Text('${cat.icon} ${cat.name}'),
              ),
            ),
          ],
          onChanged: (newVal) {
            setState(() {
              _selectedCategoryId = newVal;
              _touchedIndex = null;
            });
          },
        ),
      ),
    );
  }

  Widget _buildEmptyTrend(
    ColorScheme colorScheme,
    List<CategoryModel> categories,
  ) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 36),
          child: Column(
            children: [
              Icon(
                Icons.show_chart_rounded,
                size: 40,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.45),
              ),
              const SizedBox(height: 8),
              Text(
                'No monthly expense history yet',
                style: TextStyle(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            _buildCategoryDropdown(context, categories, colorScheme),
          ],
        ),
      ],
    );
  }
}

class _MonthlyLineChartPainter extends CustomPainter {
  final List<MonthlyPoint> points;
  final double progress;
  final Color lineColor;
  final Color textColor;
  final Color gridColor;
  final Color cardBgColor;
  final int? touchedIndex;

  _MonthlyLineChartPainter({
    required this.points,
    required this.progress,
    required this.lineColor,
    required this.textColor,
    required this.gridColor,
    required this.cardBgColor,
    this.touchedIndex,
  });

  String _formatYAxis(double value) {
    if (value == 0) return '₹0';
    if (value >= 100000) {
      return '₹${(value / 100000).toStringAsFixed(1)}L';
    }
    if (value >= 1000) {
      final k = value / 1000;
      return k % 1 == 0 ? '₹${k.toInt()}k' : '₹${k.toStringAsFixed(1)}k';
    }
    return '₹${value.toStringAsFixed(0)}';
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;

    const double leftPad = 48.0;
    const double rightPad = 14.0;
    const double topPad = 12.0;
    const double bottomPad = 28.0;

    final double plotWidth = math.max(1.0, size.width - leftPad - rightPad);
    final double plotHeight = math.max(1.0, size.height - topPad - bottomPad);

    double maxVal = 0.0;
    for (final p in points) {
      if (p.amount > maxVal) maxVal = p.amount;
    }
    if (maxVal <= 0) {
      maxVal = 1000.0;
    } else {
      // Round upper bound cleanly (~15% headroom)
      maxVal = maxVal * 1.15;
    }

    // Draw 4 subtle horizontal grid lines + Y-axis labels
    const int gridRows = 3;
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1.0;

    for (int i = 0; i <= gridRows; i++) {
      final double fraction = i / gridRows;
      final double y = topPad + plotHeight * (1.0 - fraction);
      final double labelVal = maxVal * fraction;

      canvas.drawLine(
        Offset(leftPad, y),
        Offset(leftPad + plotWidth, y),
        gridPaint,
      );

      final tp = TextPainter(
        text: TextSpan(
          text: _formatYAxis(labelVal),
          style: TextStyle(
            color: textColor,
            fontSize: 10,
            fontWeight: FontWeight.w500,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout(maxWidth: leftPad - 6);
      tp.paint(canvas, Offset(leftPad - tp.width - 6, y - tp.height / 2));
    }

    // Compute coordinates for each month
    final List<Offset> coords = [];
    for (int i = 0; i < points.length; i++) {
      final double x = points.length == 1
          ? leftPad + plotWidth / 2
          : leftPad + (plotWidth * i / (points.length - 1));
      final double normalizedY = (points[i].amount / maxVal).clamp(0.0, 1.0);
      final double y = topPad + plotHeight * (1.0 - normalizedY);
      coords.add(Offset(x, y));

      // X-axis month label
      final String monthLabel = DateFormat('MMM').format(points[i].month);
      final xTp = TextPainter(
        text: TextSpan(
          text: monthLabel,
          style: TextStyle(
            color: touchedIndex == i ? lineColor : textColor,
            fontSize: 11,
            fontWeight: touchedIndex == i ? FontWeight.bold : FontWeight.w500,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      xTp.paint(
        canvas,
        Offset(
          (x - xTp.width / 2).clamp(leftPad - 8, size.width - xTp.width),
          topPad + plotHeight + 8,
        ),
      );
    }

    if (coords.length == 1) {
      // Single month available: show smooth pulsing dot & guide
      final pt = coords.first;
      final dotPaint = Paint()..color = lineColor;
      final ringPaint = Paint()
        ..color = lineColor.withValues(alpha: 0.25)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(pt, 10 * progress, ringPaint);
      canvas.drawCircle(pt, 5 * progress, dotPaint);
      return;
    }

    // Build straight-line segments connecting each month point
    final Path fullPath = Path()..moveTo(coords.first.dx, coords.first.dy);
    for (int i = 1; i < coords.length; i++) {
      fullPath.lineTo(coords[i].dx, coords[i].dy);
    }

    // Extract progressive left-to-right sub-path using PathMetrics
    final Path animatedPath = Path();
    double maxDrawnX = leftPad;
    for (final metric in fullPath.computeMetrics()) {
      final double extractLen = metric.length * progress.clamp(0.0, 1.0);
      final sub = metric.extractPath(0.0, extractLen);
      animatedPath.addPath(sub, Offset.zero);
      final tangent = metric.getTangentForOffset(extractLen);
      if (tangent != null) {
        maxDrawnX = math.max(maxDrawnX, tangent.position.dx);
      }
    }

    // Subtle soft red fill under the drawn segment
    if (progress > 0.02) {
      canvas.save();
      canvas.clipRect(
        Rect.fromLTRB(leftPad, topPad, maxDrawnX + 1, topPad + plotHeight),
      );
      final Path fillPath = Path.from(fullPath)
        ..lineTo(coords.last.dx, topPad + plotHeight)
        ..lineTo(coords.first.dx, topPad + plotHeight)
        ..close();
      final fillPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            lineColor.withValues(alpha: 0.22),
            lineColor.withValues(alpha: 0.01),
          ],
        ).createShader(Rect.fromLTWH(leftPad, topPad, plotWidth, plotHeight));
      canvas.drawPath(fillPath, fillPaint);
      canvas.restore();
    }

    // Main red line stroke
    final linePaint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(animatedPath, linePaint);

    // Draw data dots once the line reaches each point's X coordinate
    for (int i = 0; i < coords.length; i++) {
      final pt = coords[i];
      if (pt.dx <= maxDrawnX + 2 || progress >= 0.999) {
        final bool isTouched = touchedIndex == i;
        if (isTouched) {
          canvas.drawCircle(
            pt,
            9,
            Paint()..color = lineColor.withValues(alpha: 0.22),
          );
        }
        canvas.drawCircle(pt, isTouched ? 5.5 : 4.0, Paint()..color = lineColor);
        canvas.drawCircle(
          pt,
          isTouched ? 2.5 : 1.8,
          Paint()..color = cardBgColor,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MonthlyLineChartPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.points != points ||
        oldDelegate.touchedIndex != touchedIndex ||
        oldDelegate.gridColor != gridColor ||
        oldDelegate.textColor != textColor;
  }
}
