import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../data/models/category_model.dart';
import '../data/models/transaction_model.dart';

class SmsParser {
  // Matches currency-prefixed amounts: INR 500.00, Rs. 1.00, Rs 1,200.5, ₹450
  static final RegExp _currencyAmountRegex = RegExp(
    r'(?:INR|Rs\.?|₹)\s*(\d+(?:,\d+)*(?:\.\d{1,2})?)',
    caseSensitive: false,
  );

  // Matches SBI / bank SMS formats that omit INR/Rs before the number, e.g.
  // "debited by 1.00 on date 04Dec26" or "debited with 250.00"
  static final RegExp _verbAmountRegex = RegExp(
    r'\b(?:debited|spent|paid|withdrawn|sent)\b(?:\s+(?:by|with|for|of))?\s+(?:INR|Rs\.?|₹)?\s*(\d+(?:,\d+)*(?:\.\d{1,2})?)',
    caseSensitive: false,
  );

  // Matches masked account numbers: A/C X0904, A/c XX3532, Ac **1234, A/c no. XX1234
  static final RegExp _accountRegex = RegExp(
    r'(?:A/?c|Account)\s*(?:no\.?|number)?\s*[:\-]?\s*[*xX\-\.]*(\d{3,6})\b',
    caseSensitive: false,
  );

  // Matches reference IDs across line breaks: Refno 670450175565, Ref No.\n670596811337, Ref:123456
  static final RegExp _refRegex = RegExp(
    r'(?:UPI\s*Ref(?:\s*No\.?)?|Ref\s*No\.?|Refno|Ref\s*ID|Ref|UTR)\s*[:\-.]?\s*([A-Za-z0-9]{6,})',
    caseSensitive: false,
  );

  // Matches balance strings: Bal Rs. 797.51, Avl Bal INR 10,000.00, Balance: Rs 500
  static final RegExp _balanceRegex = RegExp(
    r'(?:Avl\.?\s*)?(?:Bal(?:ance)?)\s*[:\-]?\s*(?:INR|Rs\.?|₹)\s*(\d+(?:,\d+)*(?:\.\d{1,2})?)',
    caseSensitive: false,
  );

  // Matches transfer/merchant clauses across SBI, Federal, SIB, PNB, CBoI, etc.
  static final RegExp _trfToRegex = RegExp(
    r'(?:trf\s+to|transfer(?:red)?\s+to|paid\s+to|sent\s+to|credited\s+to(?:\s+VPA)?|\bto\b)\s+([A-Za-z0-9@._&\-\/\s]{2,}?)(?=\s*(?:Ref\s*No|Refno|Ref:|UPI\s*Ref|If\s+not|Not\s+u|Avl|Bal\b|Total|on\s+\d|\n|$|\.\s|\-(?:SBI|PNB|SIB|CBoI|CBol|FEDBNK)))',
    caseSensitive: false,
  );

  static final RegExp _infoMerchantRegex = RegExp(
    r'(?:Info|towards|thru|for)\s*[:\-]?\s*([A-Za-z0-9@._&\-\/\s]{2,}?)(?=\s*(?:Ref\s*No|Refno|Ref:|UPI\s*Ref|If\s+not|Avl|Bal\b|Total|on\s+\d|\n|$|\.\s|\-(?:SBI|PNB|SIB|CBoI|CBol|FEDBNK)))',
    caseSensitive: false,
  );

  static final RegExp _bankFooterRegex = RegExp(
    r'(?:^|\s)\-(?:SBI|PNB|SIBL?|CBoI|CBol|FEDBNK|HDFC|ICICI|AXIS|KOTAK)\b',
    caseSensitive: false,
  );

  static final RegExp _debitKeywordRegex = RegExp(
    r'\b(?:debited|spent|paid|purchase|pos\s+transaction|upi\s+payment|bill\s+payment|withdrawal|withdrawn|payment\s+made|transaction\s+at|online\s+purchase|sent)\b',
    caseSensitive: false,
  );

  static final RegExp _incomingCreditRegex = RegExp(
    r'\b(?:credited\s+to\s+(?:your|ur)\s+a/?c|credited\s+with|has\s+been\s+credited|received\s+from|refund|cashback|salary|deposited|reversal)\b',
    caseSensitive: false,
  );

  static final RegExp _ignorePromoOtpRegex = RegExp(
    r'\b(?:otp|one\s+time\s+password|verification\s+code|do\s+not\s+share|login|will\s+be\s+debited|auto\-?debit\s+reminder|due\s+date|apply\s+now|pre\-?approved|loan\s+offer|requested\s+money)\b',
    caseSensitive: false,
  );

  /// Parses an incoming bank transaction SMS across Indian banks (SBI, Federal Bank,
  /// SIB, PNB, Central Bank of India, HDFC, ICICI, etc.).
  /// Optionally accepts [availableCategories] from SQLite so dynamic category names
  /// can also be matched automatically.
  static TransactionModel? parse(
    String? body,
    int? timestamp, {
    List<CategoryModel>? availableCategories,
  }) {
    if (body == null || body.trim().isEmpty) return null;

    // Normalize line breaks/excess whitespace while keeping clean spacing for regexes
    final normalized = body.replaceAll('\r', '\n').trim();

    if (_ignorePromoOtpRegex.hasMatch(normalized)) {
      return null;
    }

    final bool hasDebitKeyword = _debitKeywordRegex.hasMatch(normalized);
    if (!hasDebitKeyword) {
      return null;
    }

    // Ignore pure credit/refund/reversal SMS unless explicitly debited from account
    // (Note: some bank UPI debits say "debited from A/c ... and credited to payee VPA")
    final bool hasExplicitDebitedFromOrBy = RegExp(
      r'\bdebited\s+(?:by|with|from|for)\b|\bis\s+debited\b',
      caseSensitive: false,
    ).hasMatch(normalized);

    if (_incomingCreditRegex.hasMatch(normalized) &&
        !hasExplicitDebitedFromOrBy) {
      return null;
    }

    // Extract Amount (prefer verb-adjacent amount when bank omits INR/Rs like SBI)
    double? amount;
    final verbAmountMatch = _verbAmountRegex.firstMatch(normalized);
    if (verbAmountMatch != null) {
      amount = double.tryParse(verbAmountMatch.group(1)!.replaceAll(',', ''));
    }
    if (amount == null) {
      final currMatch = _currencyAmountRegex.firstMatch(normalized);
      if (currMatch != null) {
        amount = double.tryParse(currMatch.group(1)!.replaceAll(',', ''));
      }
    }
    if (amount == null || amount <= 0) {
      return null;
    }

    const String type = 'DEBIT';

    // Extract Account Number
    final accountMatch = _accountRegex.firstMatch(normalized);
    final String? accountNumber = accountMatch?.group(1);

    // Extract Reference ID
    final refMatch = _refRegex.firstMatch(normalized);
    final String? referenceId = refMatch?.group(1)?.trim();

    // Extract Merchant / Payee
    String merchant = _extractMerchant(normalized);

    // Extract Balance (check last balance match if "Total Bal ... Clr Bal ...")
    double? balance;
    final balMatches = _balanceRegex.allMatches(normalized).toList();
    if (balMatches.isNotEmpty) {
      balance =
          double.tryParse(balMatches.last.group(1)!.replaceAll(',', ''));
    }

    // Auto-categorize based on merchant / SMS keywords and dynamic categories
    final categorization = _categorize(
      merchant: merchant,
      fullBody: normalized,
      availableCategories: availableCategories,
    );

    final DateTime txTimestamp = (timestamp != null && timestamp > 0)
        ? DateTime.fromMillisecondsSinceEpoch(timestamp)
        : DateTime.now();

    // Deterministic deduplication hash
    final String dedupKey = referenceId != null && referenceId.isNotEmpty
        ? '${amount}_${type}_${accountNumber ?? ''}_ref_$referenceId'
        : '${amount}_${type}_${accountNumber ?? ''}_${normalized.replaceAll(RegExp(r'\s+'), ' ')}';
    final String hash = sha256.convert(utf8.encode(dedupKey)).toString();

    return TransactionModel(
      amount: amount,
      merchant: merchant,
      timestamp: txTimestamp,
      type: type,
      categoryId: categorization.$1,
      isCategorized: categorization.$2,
      smsBody: body,
      accountNumber: accountNumber,
      balance: balance,
      referenceId: referenceId,
      source: 'SMS',
      smsHash: hash,
    );
  }

  static String _extractMerchant(String normalized) {
    String? candidate;

    final trfMatch = _trfToRegex.firstMatch(normalized);
    if (trfMatch != null) {
      candidate = trfMatch.group(1)?.trim();
    }

    if (candidate == null || candidate.isEmpty) {
      final infoMatch = _infoMerchantRegex.firstMatch(normalized);
      if (infoMatch != null) {
        candidate = infoMatch.group(1)?.trim();
      }
    }

    if (candidate != null && candidate.isNotEmpty) {
      candidate = candidate
          .replaceAll(_bankFooterRegex, '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .replaceAll(RegExp(r'^[\s\-:./]+|[\s\-:./]+$'), '')
          .trim();

      // Handle UPI/12345/MerchantName or UPI/P2M/12345/Merchant
      if (candidate.toUpperCase().startsWith('UPI/') ||
          candidate.toUpperCase().startsWith('POS/')) {
        final parts =
            candidate.split('/').where((p) => p.trim().isNotEmpty).toList();
        if (parts.isNotEmpty) {
          // Pick last non-numeric meaningful segment
          final nonNumeric = parts.reversed
              .firstWhere((p) => !RegExp(r'^\d+$').hasMatch(p.trim()),
                  orElse: () => parts.last);
          candidate = nonNumeric.trim();
        }
      }

      final lowerCand = candidate.toLowerCase();
      if (candidate.isEmpty ||
          lowerCand == 'upi' ||
          lowerCand == 'your a/c' ||
          lowerCand.startsWith('a/c') ||
          RegExp(r'^\d{10,}$').hasMatch(candidate)) {
        candidate = null;
      }
    }

    if (candidate != null && candidate.isNotEmpty) {
      return candidate;
    }

    final lowerBody = normalized.toLowerCase();
    if (lowerBody.contains('upi')) return 'UPI Payment';
    if (lowerBody.contains('atm')) return 'ATM Withdrawal';
    if (lowerBody.contains('pos')) return 'POS Purchase';
    return 'Bank Expense';
  }

  static (int, bool) _categorize({
    required String merchant,
    required String fullBody,
    List<CategoryModel>? availableCategories,
  }) {
    final lowerMerchant = merchant.toLowerCase();
    final lowerBody = fullBody.toLowerCase();

    int? resolveByName(List<String> names, int fallbackId) {
      if (availableCategories == null || availableCategories.isEmpty) {
        return fallbackId;
      }
      for (final targetName in names) {
        for (final cat in availableCategories) {
          if (cat.id != null &&
              cat.name.toLowerCase().trim() == targetName.toLowerCase()) {
            return cat.id;
          }
        }
      }
      return fallbackId;
    }

    // 1. Food keywords
    if (_matchesAny(lowerMerchant, const [
      'swiggy',
      'zomato',
      'restaurant',
      'cafe',
      'coffee',
      'bakery',
      'pizza',
      'burger',
      'kfc',
      'mcdonald',
      'domino',
      'biryani',
      'hotel',
      'mess',
      'canteen',
      'tea',
      'food',
      'eats',
      'blinkit',
      'zepto',
      'instamart',
      'bigbasket',
    ])) {
      return (resolveByName(['food'], 1) ?? 1, true);
    }

    // 2. Petrol / Fuel keywords
    if (_matchesAny(lowerMerchant, const [
      'indian oil',
      'indianoil',
      'iocl',
      'hpcl',
      'bpcl',
      'bharat petroleum',
      'hindustan petroleum',
      'petrol',
      'diesel',
      'fuel',
      'shell',
      'nayara',
      'jio-bp',
      'pump',
    ])) {
      return (resolveByName(['petrol', 'fuel'], 2) ?? 2, true);
    }

    // 3. Travel / Transport keywords
    if (_matchesAny(lowerMerchant, const [
      'irctc',
      'uber',
      'ola',
      'rapido',
      'metro',
      'ksrtc',
      'redbus',
      'makemytrip',
      'goibibo',
      'indigo',
      'air india',
      'fastag',
      'toll',
      'ticket',
      'railway',
      'cab',
    ])) {
      return (resolveByName(['travel', 'transport'], 3) ?? 3, true);
    }

    // 4. Entertainment keywords
    if (_matchesAny(lowerMerchant, const [
      'bookmyshow',
      'movie',
      'cinema',
      'pvr',
      'inox',
      'netflix',
      'spotify',
      'prime video',
      'hotstar',
      'youtube',
      'playstation',
      'steam',
      'gaming',
    ])) {
      return (resolveByName(['entertainment'], 4) ?? 4, true);
    }

    // 5. Maintenance / Utilities / Bills keywords
    if (_matchesAny(lowerMerchant, const [
      'electricity',
      'kseb',
      'bescom',
      'tata power',
      'asianet',
      'jio fiber',
      'jio',
      'airtel',
      'vi ',
      'bsnl',
      'recharge',
      'broadband',
      'wifi',
      'water bill',
      'gas',
      'rent',
      'maintenance',
    ])) {
      return (resolveByName(['maintenance', 'bills', 'utilities'], 5) ?? 5, true);
    }

    // 6. Match against any custom user-created categories stored in SQLite
    if (availableCategories != null) {
      for (final cat in availableCategories) {
        if (cat.id == null || cat.name.trim().length < 3) continue;
        final catLower = cat.name.toLowerCase().trim();
        if (catLower == 'other') continue;
        if (lowerMerchant.contains(catLower) || lowerBody.contains(' $catLower ')) {
          return (cat.id!, true);
        }
      }
    }

    // Unknown merchant: keep uncategorized so user can pick any category cleanly
    return (resolveByName(['other'], 6) ?? 6, false);
  }

  static bool _matchesAny(String text, List<String> keywords) {
    for (final k in keywords) {
      if (text.contains(k)) return true;
    }
    return false;
  }
}
