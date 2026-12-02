import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

@immutable
class HighlightedTransactionRequest {
  final int transactionId;
  final bool openCategorySelector;
  final int nonce;

  const HighlightedTransactionRequest({
    required this.transactionId,
    this.openCategorySelector = false,
    required this.nonce,
  });
}

/// Controls the active bottom-navigation tab in [MainPage] (0 = Trackit/Insights, 1 = History).
final mainTabIndexProvider = StateProvider<int>((ref) => 0);

/// Controls the active category/status filter chip in [HistoryPage].
final historyFilterProvider = StateProvider<String>((ref) => 'All');

/// Holds a pending or active highlighted transaction request triggered by tapping a notification.
final highlightedTransactionProvider =
    StateProvider<HighlightedTransactionRequest?>((ref) => null);

/// Incremented whenever the Dashboard/Insights page is explicitly reloaded
/// (pull-to-refresh, switching back to Dashboard tab, or resuming from background)
/// so money-counting and trend-line animations replay smoothly.
final dashboardReloadNonceProvider = StateProvider<int>((ref) => 0);
