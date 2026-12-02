import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../core/constants.dart';

/// Legacy/helper computation kept for compatibility & monotonic range verification.
int computeMoneyStartValue(int targetAmount) {
  if (targetAmount <= 0) return 0;
  return (targetAmount - 100).clamp(0, targetAmount);
}

int computeMoneyMilestone(int startAmount, int targetAmount) {
  if (targetAmount <= startAmount) return targetAmount;
  final int roundedHundred = (targetAmount ~/ 100) * 100;
  if (roundedHundred > startAmount && roundedHundred < targetAmount) {
    return roundedHundred;
  }
  final int span = targetAmount - startAmount;
  final int tail = math.min(18, math.max(1, span ~/ 4));
  return targetAmount - tail;
}

double evaluateContinuousMoneyValue({
  required int start,
  required int milestone,
  required int target,
  required double progress,
}) {
  final t = progress.clamp(0.0, 1.0);
  if (t <= 0.0) return start.toDouble();
  if (t >= 1.0) return target.toDouble();

  const double split = 0.25;
  if (t < split) {
    final double localT = t / split;
    final double eased = 1.0 - math.pow(1.0 - localT, 1.35);
    final double val = start + (milestone - start) * eased;
    return start <= milestone
        ? val.clamp(start.toDouble(), milestone.toDouble())
        : val.clamp(milestone.toDouble(), start.toDouble());
  } else {
    final double localT = (t - split) / (1.0 - split);
    final double eased = 1.0 - math.pow(1.0 - localT, 4.2);
    final double val = milestone + (target - milestone) * eased;
    return milestone <= target
        ? val.clamp(milestone.toDouble(), target.toDouble())
        : val.clamp(target.toDouble(), milestone.toDouble());
  }
}

int evaluateMoneyStep({
  required int start,
  required int milestone,
  required int target,
  required double progress,
}) {
  final val = evaluateContinuousMoneyValue(
    start: start,
    milestone: milestone,
    target: target,
    progress: progress,
  );
  if (progress >= 1.0) return target;
  return val.floor().clamp(math.min(start, target), math.max(start, target));
}

/// Returns how many full digit increments a wheel at [placeIndex] spins on load/reload.
/// [placeIndex]: 0 = ones (fastest), 1 = tens (slower), 2 = hundreds (much slower),
/// 3 = thousands (even slower), 4+ = slowest.
int computeReelStepsForPlace(int placeIndex) {
  switch (placeIndex) {
    case 0:
      return 34; // Ones position: fastest continuous roll
    case 1:
      return 18; // Tens position: reduced speed
    case 2:
      return 9; // Hundreds position: much slower
    case 3:
      return 4; // Thousands position: much slower than hundreds
    default:
      return 2; // Ten-thousands / Lakhs+: slowest
  }
}

/// Computes normalized local progress [0.0..1.0] for [placeIndex] with smooth
/// deceleration toward the end so every digit position settles gently.
double evaluateReelProgressForPlace({
  required int placeIndex,
  required double progress,
}) {
  final double t = progress.clamp(0.0, 1.0);
  if (t <= 0.0) return 0.0;
  if (t >= 1.0) return 1.0;

  final double endRatio = switch (placeIndex) {
    0 => 1.00,
    1 => 0.93,
    2 => 0.85,
    3 => 0.77,
    _ => 0.70,
  };

  final double localT = (t / endRatio).clamp(0.0, 1.0);
  return (1.0 - math.pow(1.0 - localT, 4.0)).clamp(0.0, 1.0);
}

/// Evaluates the continuous reel position (where integer part mod 10 is the current
/// visible digit and fractional part is vertical scroll offset toward next digit).
double evaluatePlaceReelValue({
  required int targetDigit,
  required int steps,
  required double placeProgress,
  required bool rollUp,
}) {
  if (steps <= 0) return targetDigit.toDouble();
  final double startVal =
      rollUp ? (targetDigit - steps).toDouble() : (targetDigit + steps).toDouble();
  final double p = placeProgress.clamp(0.0, 1.0);
  if (p >= 1.0) return targetDigit.toDouble();
  return startVal + (targetDigit - startVal) * p;
}

class _DigitSpec {
  final int placeIndex; // 0 = ones, 1 = tens, 2 = hundreds, ... (-1 for comma/symbol)
  final String char;
  final int targetDigit;

  const _DigitSpec({
    required this.placeIndex,
    required this.char,
    required this.targetDigit,
  });
}

class AnimatedMoneyText extends StatefulWidget {
  final double amount;
  final TextStyle? style;
  final String prefix;
  final String? selectionKey;
  final bool showDecimalsIfAny;
  final Duration duration;
  final TextAlign? textAlign;
  final int? maxLines;

  const AnimatedMoneyText({
    super.key,
    required this.amount,
    this.style,
    this.prefix = AppStrings.currency,
    this.selectionKey,
    this.showDecimalsIfAny = true,
    this.duration = const Duration(milliseconds: 2100),
    this.textAlign,
    this.maxLines,
  });

  @override
  State<AnimatedMoneyText> createState() => _AnimatedMoneyTextState();
}

class _AnimatedMoneyTextState extends State<AnimatedMoneyText>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  ValueNotifier<double>? _progressNotifier;
  ValueNotifier<bool>? _isSettledNotifier;

  int _targetInt = 0;
  bool _rollUp = true;
  List<_DigitSpec> _specs = const [];
  Map<int, int> _stepsByPlace = const {};

  static final NumberFormat _intFormat = NumberFormat('#,##,##0', 'en_IN');
  static final NumberFormat _decFormat = NumberFormat('#,##,##0.00', 'en_IN');

  @override
  void initState() {
    super.initState();
    _ensureInitialized(startAnimation: true);
  }

  /// Lazily ensures notifiers & controller are initialized safely even if state
  /// was preserved across a hot reload where new fields were introduced.
  void _ensureInitialized({bool startAnimation = false}) {
    final bool needsInit = _progressNotifier == null ||
        _isSettledNotifier == null ||
        _controller == null;

    if (!needsInit) return;

    _targetInt = widget.amount.round().clamp(0, 1 << 50);
    _rollUp = true;
    _configureFullRoll(_targetInt);

    _progressNotifier ??= ValueNotifier<double>(_targetInt == 0 ? 1.0 : 0.0);
    _isSettledNotifier ??= ValueNotifier<bool>(_targetInt == 0);

    if (_controller == null) {
      _controller = AnimationController(
        vsync: this,
        duration: widget.duration,
      )
        ..addListener(() {
          _progressNotifier?.value = _controller?.value ?? 1.0;
        })
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed) {
            _progressNotifier?.value = 1.0;
            _isSettledNotifier?.value = true;
          }
        });

      if (_targetInt > 0 && startAnimation) {
        _controller!.forward(from: 0.0);
      } else {
        _progressNotifier!.value = 1.0;
        _isSettledNotifier!.value = true;
      }
    }
  }

  List<_DigitSpec> _buildDigitSpecs(int amountInt) {
    final String formatted = _intFormat.format(amountInt);
    int place = 0;
    final List<_DigitSpec> reversed = [];
    for (int i = formatted.length - 1; i >= 0; i--) {
      final ch = formatted[i];
      final parsed = int.tryParse(ch);
      if (parsed != null) {
        reversed.add(_DigitSpec(placeIndex: place, char: ch, targetDigit: parsed));
        place++;
      } else {
        reversed.add(_DigitSpec(placeIndex: -1, char: ch, targetDigit: -1));
      }
    }
    return reversed.reversed.toList();
  }

  void _configureFullRoll(int targetAmount) {
    _specs = _buildDigitSpecs(targetAmount);
    final Map<int, int> steps = {};
    for (final spec in _specs) {
      if (spec.placeIndex >= 0) {
        steps[spec.placeIndex] =
            targetAmount == 0 ? 0 : computeReelStepsForPlace(spec.placeIndex);
      }
    }
    _stepsByPlace = steps;
  }

  void _configureDeltaRoll(int oldAmount, int newAmount) {
    final oldSpecs = _buildDigitSpecs(oldAmount);
    final newSpecs = _buildDigitSpecs(newAmount);

    final Map<int, int> oldByPlace = {
      for (final s in oldSpecs)
        if (s.placeIndex >= 0) s.placeIndex: s.targetDigit,
    };

    final bool increasing = newAmount >= oldAmount;
    _rollUp = increasing;

    final Map<int, int> steps = {};
    for (final spec in newSpecs) {
      if (spec.placeIndex < 0) continue;
      final oldDigit = oldByPlace[spec.placeIndex] ?? 0;
      final newDigit = spec.targetDigit;
      if (oldDigit == newDigit) {
        steps[spec.placeIndex] = 0;
      } else {
        final int diff = increasing
            ? (newDigit - oldDigit + 10) % 10
            : (oldDigit - newDigit + 10) % 10;
        final int extraSpins = switch (spec.placeIndex) {
          0 => 20,
          1 => 10,
          2 => 0,
          _ => 0,
        };
        steps[spec.placeIndex] = diff + extraSpins;
      }
    }

    _specs = newSpecs;
    _stepsByPlace = steps;
  }

  @override
  void didUpdateWidget(covariant AnimatedMoneyText oldWidget) {
    super.didUpdateWidget(oldWidget);
    _ensureInitialized(startAnimation: false);

    final bool keyChanged = widget.selectionKey != oldWidget.selectionKey;
    final bool amountChanged = (widget.amount - oldWidget.amount).abs() > 0.001;

    if (!keyChanged && !amountChanged) {
      return;
    }

    final int oldTargetInt = _targetInt;
    final int newTargetInt = widget.amount.round().clamp(0, 1 << 50);
    _targetInt = newTargetInt;

    if (keyChanged || oldTargetInt == 0) {
      _rollUp = true;
      _configureFullRoll(newTargetInt);
    } else {
      _configureDeltaRoll(oldTargetInt, newTargetInt);
    }

    final bool hasAnyMovement = _stepsByPlace.values.any((s) => s > 0);
    if (!hasAnyMovement || (newTargetInt == 0 && !amountChanged)) {
      _controller?.stop();
      _progressNotifier?.value = 1.0;
      _isSettledNotifier?.value = true;
    } else {
      _isSettledNotifier?.value = false;
      _progressNotifier?.value = 0.0;
      _controller?.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    _progressNotifier?.dispose();
    _isSettledNotifier?.dispose();
    super.dispose();
  }

  String _formatFinalAmount(double value) {
    if (widget.showDecimalsIfAny && (value - value.truncate()).abs() > 0.005) {
      return '${widget.prefix}${_decFormat.format(value)}';
    }
    return '${widget.prefix}${_intFormat.format(value.round())}';
  }

  @override
  Widget build(BuildContext context) {
    _ensureInitialized(startAnimation: true);

    final effectiveStyle = (widget.style ?? const TextStyle()).copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    final settledNotifier = _isSettledNotifier!;
    final progressNotifier = _progressNotifier!;

    return ValueListenableBuilder<bool>(
      valueListenable: settledNotifier,
      builder: (context, isSettled, _) {
        if (isSettled) {
          return Text(
            _formatFinalAmount(widget.amount),
            style: effectiveStyle,
            textAlign: widget.textAlign,
            maxLines: widget.maxLines,
          );
        }

        final MainAxisAlignment alignment = switch (widget.textAlign) {
          TextAlign.center => MainAxisAlignment.center,
          TextAlign.right || TextAlign.end => MainAxisAlignment.end,
          _ => MainAxisAlignment.start,
        };

        return ValueListenableBuilder<double>(
          valueListenable: progressNotifier,
          builder: (context, progress, _) {
            return Semantics(
              label: _formatFinalAmount(widget.amount),
              excludeSemantics: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: alignment,
                children: [
                  if (widget.prefix.isNotEmpty)
                    Text(widget.prefix, style: effectiveStyle),
                  ..._specs.map((spec) {
                    if (spec.placeIndex < 0) {
                      return Text(spec.char, style: effectiveStyle);
                    }

                    final int steps = _stepsByPlace[spec.placeIndex] ?? 0;
                    if (steps == 0 || progress >= 1.0) {
                      return Text(spec.char, style: effectiveStyle);
                    }

                    final double placeProgress = evaluateReelProgressForPlace(
                      placeIndex: spec.placeIndex,
                      progress: progress,
                    );
                    final double reelVal = evaluatePlaceReelValue(
                      targetDigit: spec.targetDigit,
                      steps: steps,
                      placeProgress: placeProgress,
                      rollUp: _rollUp,
                    );

                    final int currFloor =
                        _rollUp ? reelVal.floor() : reelVal.ceil();
                    final int nextFloor =
                        _rollUp ? currFloor + 1 : currFloor - 1;
                    final double fraction = _rollUp
                        ? (reelVal - currFloor).clamp(0.0, 1.0)
                        : (currFloor - reelVal).clamp(0.0, 1.0);

                    final int currDigit = ((currFloor % 10) + 10) % 10;
                    final int nextDigit = ((nextFloor % 10) + 10) % 10;

                    return _RollingDigitWheel(
                      currChar: currDigit.toString(),
                      nextChar: nextDigit.toString(),
                      fraction: fraction,
                      rollUp: _rollUp,
                      style: effectiveStyle,
                    );
                  }),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _RollingDigitWheel extends StatelessWidget {
  final String currChar;
  final String nextChar;
  final double fraction;
  final bool rollUp;
  final TextStyle style;

  const _RollingDigitWheel({
    required this.currChar,
    required this.nextChar,
    required this.fraction,
    required this.rollUp,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    final double currDy = rollUp ? -fraction : fraction;
    final double nextDy = rollUp ? (1.0 - fraction) : -(1.0 - fraction);
    final double currOpacity = (1.0 - (currDy.abs() * 0.45)).clamp(0.0, 1.0);
    final double nextOpacity = (1.0 - (nextDy.abs() * 0.45)).clamp(0.0, 1.0);

    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (Rect bounds) {
        return const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            Colors.white,
            Colors.white,
            Colors.transparent,
          ],
          stops: [0.0, 0.20, 0.80, 1.0],
        ).createShader(bounds);
      },
      child: ClipRect(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2.0),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Opacity(
                opacity: 0.0,
                child: Text('8', style: style),
              ),
              FractionalTranslation(
                translation: Offset(0, currDy),
                child: Opacity(
                  opacity: currOpacity,
                  child: Text(currChar, style: style),
                ),
              ),
              FractionalTranslation(
                translation: Offset(0, nextDy),
                child: Opacity(
                  opacity: nextOpacity,
                  child: Text(nextChar, style: style),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
