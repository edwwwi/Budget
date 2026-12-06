import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:sqflite/sqflite.dart';
import '../../data/database/database_helper.dart';
import 'budget_service.dart';

class ImportResult {
  final bool success;
  final int totalImported;
  final int totalSkipped;
  final int categoriesCreated;
  final String? errorMessage;

  ImportResult({
    required this.success,
    required this.totalImported,
    required this.totalSkipped,
    this.categoriesCreated = 0,
    this.errorMessage,
  });
}

class TransactionImportService {
  static final TransactionImportService _instance =
      TransactionImportService._internal();
  factory TransactionImportService() => _instance;
  TransactionImportService._internal();

  static const List<String> _fallbackColors = [
    '0xFFE91E63',
    '0xFF3F51B5',
    '0xFF00BCD4',
    '0xFF8BC34A',
    '0xFFFF5722',
    '0xFF795548',
    '0xFF607D8B',
    '0xFF6C63FF',
  ];

  /// Prompts user to pick a CSV or JSON file and imports transactions.
  Future<ImportResult> pickAndImportFile() async {
    try {
      final FilePickerResult? result = await FilePicker.pickFiles(
        type: FileType.any,
        allowMultiple: false,
      );

      if (result == null || result.files.isEmpty) {
        return ImportResult(success: false, totalImported: 0, totalSkipped: 0);
      }

      final file = result.files.first;
      String content;

      if (file.bytes != null) {
        content = utf8.decode(file.bytes!);
      } else if (file.path != null) {
        content = await File(file.path!).readAsString();
      } else {
        return ImportResult(
          success: false,
          totalImported: 0,
          totalSkipped: 0,
          errorMessage: 'Could not read selected file.',
        );
      }

      return await importFromString(content);
    } catch (e) {
      debugPrint('Error picking/importing file: $e');
      return ImportResult(
        success: false,
        totalImported: 0,
        totalSkipped: 0,
        errorMessage: e.toString(),
      );
    }
  }

  /// Parses CSV or JSON text and imports transactions + categories into SQLite.
  Future<ImportResult> importFromString(String content) async {
    final trimmed = content.trim();
    if (trimmed.isEmpty) {
      return ImportResult(
        success: false,
        totalImported: 0,
        totalSkipped: 0,
        errorMessage: 'File content is empty.',
      );
    }

    if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
      return await _importFromJson(trimmed);
    } else {
      return await _importFromCsv(trimmed);
    }
  }

  Future<(int, int)> _ensureCategoryExists({
    required Transaction txn,
    required Map<String, int> categoryNameToId,
    required String rawName,
    String? icon,
    String? color,
    double? monthlyLimit,
    bool? budgetEnabled,
    bool? isFavorite,
    int colorSeed = 0,
  }) async {
    final trimmedName = rawName.trim();
    if (trimmedName.isEmpty) {
      return (categoryNameToId['other'] ?? 6, 0);
    }

    final key = trimmedName.toLowerCase();
    final existingId = categoryNameToId[key];
    final now = DateTime.now().toIso8601String();

    if (existingId != null) {
      // Update metadata if explicitly provided from backup
      final Map<String, Object?> updates = {};
      if (monthlyLimit != null && monthlyLimit > 0) {
        updates['monthly_limit'] = monthlyLimit;
        updates['budget_enabled'] = (budgetEnabled ?? true) ? 1 : 0;
      }
      if (isFavorite != null && isFavorite) {
        updates['is_favorite'] = 1;
      }
      if (updates.isNotEmpty) {
        updates['updated_at'] = now;
        await txn.update(
          'categories',
          updates,
          where: 'id = ?',
          whereArgs: [existingId],
        );
      }
      return (existingId, 0);
    }

    // Create missing custom category cleanly so transactions never fall back to Other!
    final pickedColor = (color != null && color.trim().startsWith('0x'))
        ? color.trim()
        : _fallbackColors[colorSeed % _fallbackColors.length];
    final pickedIcon = (icon != null && icon.trim().isNotEmpty)
        ? icon.trim()
        : '🏷️';

    final newId = await txn.insert('categories', {
      'name': trimmedName,
      'icon': pickedIcon,
      'color': pickedColor,
      'is_default': 0,
      'is_favorite': (isFavorite ?? false) ? 1 : 0,
      'monthly_limit': (monthlyLimit != null && monthlyLimit > 0) ? monthlyLimit : null,
      'budget_enabled': (budgetEnabled == true && monthlyLimit != null && monthlyLimit > 0) ? 1 : 0,
      'budget_alert_state': 'NONE',
      'budget_alert_month': null,
      'created_at': now,
      'updated_at': now,
    });

    categoryNameToId[key] = newId;
    return (newId, 1);
  }

  Future<ImportResult> _importFromCsv(String csvContent) async {
    try {
      final lines = const LineSplitter().convert(csvContent);
      if (lines.isEmpty) {
        return ImportResult(
          success: false,
          totalImported: 0,
          totalSkipped: 0,
          errorMessage: 'No data lines found in CSV.',
        );
      }

      final dbHelper = DatabaseHelper();
      final db = await dbHelper.database;
      final categories = await dbHelper.getCategories();
      final Map<String, int> categoryNameToId = {
        for (var c in categories) c.name.toLowerCase().trim(): c.id ?? 6,
      };

      int dateIndex = -1;
      int amountIndex = -1;
      int merchantIndex = -1;
      int typeIndex = -1;
      int categoryIndex = -1;
      int noteIndex = -1;
      int catIconIndex = -1;
      int catColorIndex = -1;
      int limitIndex = -1;
      int budgetEnabledIndex = -1;
      int favoriteIndex = -1;

      int startIndex = 0;
      final firstLineParsed = _parseCsvLine(lines.first);

      for (int i = 0; i < firstLineParsed.length; i++) {
        final col = firstLineParsed[i].toLowerCase().trim().replaceAll('"', '');
        if (col.contains('date') || col.contains('time')) {
          dateIndex = i;
        } else if (col.contains('amount') || col.contains('amt')) {
          amountIndex = i;
        } else if (col.contains('merchant') ||
            col.contains('description') ||
            col.contains('title') ||
            col.contains('party')) {
          merchantIndex = i;
        } else if (col.contains('type')) {
          typeIndex = i;
        } else if (col == 'category' || col == 'category name') {
          categoryIndex = i;
        } else if (col.contains('note')) {
          noteIndex = i;
        } else if (col.contains('categoryicon')) {
          catIconIndex = i;
        } else if (col.contains('categorycolor')) {
          catColorIndex = i;
        } else if (col.contains('monthlylimit')) {
          limitIndex = i;
        } else if (col.contains('budgetenabled')) {
          budgetEnabledIndex = i;
        } else if (col.contains('isfavorite')) {
          favoriteIndex = i;
        } else if (col.contains('category') && categoryIndex == -1) {
          categoryIndex = i;
        }
      }

      final bool hasHeader =
          dateIndex != -1 || amountIndex != -1 || merchantIndex != -1;
      if (hasHeader) {
        startIndex = 1;
        if (dateIndex == -1) dateIndex = 0;
        if (amountIndex == -1) amountIndex = 1;
        if (merchantIndex == -1) merchantIndex = 2;
        if (typeIndex == -1) typeIndex = 3;
        if (categoryIndex == -1) categoryIndex = 4;
        if (noteIndex == -1) noteIndex = 5;
      } else {
        dateIndex = 0;
        amountIndex = 1;
        merchantIndex = 2;
        typeIndex = 3;
        categoryIndex = 4;
        noteIndex = 5;
      }

      int importedCount = 0;
      int skippedCount = 0;
      int categoriesCreated = 0;

      await db.transaction((txn) async {
        // Pass 1: Restore explicit [CATEGORY_BACKUP] rows first (includes 0-tx categories & limits)
        for (int i = startIndex; i < lines.length; i++) {
          final line = lines[i].trim();
          if (line.isEmpty) continue;
          final fields = _parseCsvLine(line);
          if (fields.isEmpty) continue;

          final marker = fields[0].replaceAll('"', '').trim();
          if (marker == '[CATEGORY_BACKUP]' && fields.length >= 2) {
            final name = fields[1].replaceAll('"', '').trim();
            final icon = fields.length > 2 ? fields[2].replaceAll('"', '').trim() : null;
            final color = fields.length > 3 ? fields[3].replaceAll('"', '').trim() : null;
            final limitStr = fields.length > 4 ? fields[4].replaceAll('"', '').trim() : '';
            final limitVal = double.tryParse(limitStr);
            final budgetEnabled = fields.length > 5 && fields[5].replaceAll('"', '').trim() == '1';
            final isFav = fields.length > 6 && fields[6].replaceAll('"', '').trim() == '1';

            final res = await _ensureCategoryExists(
              txn: txn,
              categoryNameToId: categoryNameToId,
              rawName: name,
              icon: icon,
              color: color,
              monthlyLimit: limitVal,
              budgetEnabled: budgetEnabled,
              isFavorite: isFav,
              colorSeed: categoriesCreated,
            );
            categoriesCreated += res.$2;
          }
        }

        // Pass 2: Import transaction rows and auto-create any missing custom categories
        for (int i = startIndex; i < lines.length; i++) {
          final line = lines[i].trim();
          if (line.isEmpty) continue;

          final fields = _parseCsvLine(line);
          if (fields.isNotEmpty &&
              fields[0].replaceAll('"', '').trim() == '[CATEGORY_BACKUP]') {
            continue;
          }

          if (fields.length <= amountIndex) {
            skippedCount++;
            continue;
          }

          final amountStr = fields[amountIndex]
              .replaceAll('"', '')
              .replaceAll('₹', '')
              .replaceAll(',', '')
              .trim();
          final double? amount = double.tryParse(amountStr);
          if (amount == null) {
            skippedCount++;
            continue;
          }

          final dateStr = (dateIndex < fields.length)
              ? fields[dateIndex].replaceAll('"', '').trim()
              : '';
          final DateTime timestamp = _parseDateTime(dateStr);

          final merchant = (merchantIndex < fields.length)
              ? fields[merchantIndex].replaceAll('"', '').trim()
              : 'Unknown';

          String type = 'DEBIT';
          if (typeIndex < fields.length) {
            final t = fields[typeIndex].replaceAll('"', '').trim().toUpperCase();
            if (t.contains('CREDIT') || t.contains('INCOME')) {
              type = 'CREDIT';
            }
          }

          String categoryName = 'Other';
          if (categoryIndex < fields.length) {
            final rawCat = fields[categoryIndex].replaceAll('"', '').trim();
            if (rawCat.isNotEmpty) categoryName = rawCat;
          }

          final bool isUncat = categoryName.toLowerCase() == 'uncategorized';
          int categoryId = categoryNameToId['other'] ?? 6;
          if (!isUncat) {
            final String? colIcon = (catIconIndex != -1 && catIconIndex < fields.length)
                ? fields[catIconIndex].replaceAll('"', '').trim()
                : null;
            final String? colColor = (catColorIndex != -1 && catColorIndex < fields.length)
                ? fields[catColorIndex].replaceAll('"', '').trim()
                : null;
            final double? colLimit = (limitIndex != -1 && limitIndex < fields.length)
                ? double.tryParse(fields[limitIndex].replaceAll('"', '').trim())
                : null;
            final bool? colEnabled =
                (budgetEnabledIndex != -1 && budgetEnabledIndex < fields.length)
                    ? fields[budgetEnabledIndex].replaceAll('"', '').trim() == '1'
                    : null;
            final bool? colFav =
                (favoriteIndex != -1 && favoriteIndex < fields.length)
                    ? fields[favoriteIndex].replaceAll('"', '').trim() == '1'
                    : null;

            final ensured = await _ensureCategoryExists(
              txn: txn,
              categoryNameToId: categoryNameToId,
              rawName: categoryName,
              icon: colIcon,
              color: colColor,
              monthlyLimit: colLimit,
              budgetEnabled: colEnabled,
              isFavorite: colFav,
              colorSeed: categoriesCreated,
            );
            categoryId = ensured.$1;
            categoriesCreated += ensured.$2;
          }

          String? note;
          if (noteIndex < fields.length) {
            note = fields[noteIndex].replaceAll('"', '').trim();
            if (note.isEmpty) note = null;
          }

          final rawHash =
              '${amount}_${type}_${merchant}_${timestamp.millisecondsSinceEpoch}';
          final hash = sha256.convert(utf8.encode(rawHash)).toString();

          final existing = await txn.query(
            'transactions',
            where: 'sms_hash = ?',
            whereArgs: [hash],
          );

          if (existing.isNotEmpty) {
            skippedCount++;
            continue;
          }

          await txn.insert('transactions', {
            'amount': amount,
            'merchant': merchant.isEmpty ? 'Unknown' : merchant,
            'timestamp': timestamp.toIso8601String(),
            'type': type,
            'category_id': categoryId,
            'is_categorized': isUncat ? 0 : 1,
            'sms_body': '',
            'source': 'IMPORT',
            'sms_hash': hash,
            'note': note,
            'created_at': DateTime.now().toIso8601String(),
            'updated_at': DateTime.now().toIso8601String(),
          });

          importedCount++;
        }
      });

      await BudgetService().checkAllBudgetLimits(db: db);

      return ImportResult(
        success: true,
        totalImported: importedCount,
        totalSkipped: skippedCount,
        categoriesCreated: categoriesCreated,
      );
    } catch (e, stack) {
      debugPrint('Error parsing CSV: $e\n$stack');
      return ImportResult(
        success: false,
        totalImported: 0,
        totalSkipped: 0,
        errorMessage: 'CSV format error: $e',
      );
    }
  }

  Future<ImportResult> _importFromJson(String jsonString) async {
    try {
      final List<dynamic> list = jsonDecode(jsonString);
      final dbHelper = DatabaseHelper();
      final db = await dbHelper.database;
      final categories = await dbHelper.getCategories();
      final Map<String, int> categoryNameToId = {
        for (var c in categories) c.name.toLowerCase().trim(): c.id ?? 6,
      };

      int importedCount = 0;
      int skippedCount = 0;
      int categoriesCreated = 0;

      await db.transaction((txn) async {
        for (var item in list) {
          if (item is! Map) {
            skippedCount++;
            continue;
          }

          final amountNum = item['amount'];
          final double? amount =
              amountNum != null ? (amountNum as num).toDouble() : null;
          if (amount == null) {
            skippedCount++;
            continue;
          }

          final merchant = item['merchant']?.toString() ?? 'Unknown';
          final timestampStr =
              item['timestamp']?.toString() ?? item['date']?.toString() ?? '';
          final timestamp = _parseDateTime(timestampStr);
          final type = (item['type']?.toString().toUpperCase() == 'CREDIT')
              ? 'CREDIT'
              : 'DEBIT';

          final catStr = item['category']?.toString() ?? '';
          int categoryId = categoryNameToId['other'] ?? 6;
          if (catStr.isNotEmpty) {
            final res = await _ensureCategoryExists(
              txn: txn,
              categoryNameToId: categoryNameToId,
              rawName: catStr,
              colorSeed: categoriesCreated,
            );
            categoryId = res.$1;
            categoriesCreated += res.$2;
          } else if (item['category_id'] != null) {
            categoryId = (item['category_id'] as num).toInt();
          }

          final note = item['note']?.toString();
          final rawHash =
              '${amount}_${type}_${merchant}_${timestamp.millisecondsSinceEpoch}';
          final hash = item['sms_hash']?.toString() ??
              sha256.convert(utf8.encode(rawHash)).toString();

          final existing = await txn.query(
            'transactions',
            where: 'sms_hash = ?',
            whereArgs: [hash],
          );

          if (existing.isNotEmpty) {
            skippedCount++;
            continue;
          }

          await txn.insert('transactions', {
            'amount': amount,
            'merchant': merchant,
            'timestamp': timestamp.toIso8601String(),
            'type': type,
            'category_id': categoryId,
            'is_categorized': 1,
            'sms_body': item['sms_body']?.toString() ?? '',
            'source': 'IMPORT',
            'sms_hash': hash,
            'note': note,
            'created_at': DateTime.now().toIso8601String(),
            'updated_at': DateTime.now().toIso8601String(),
          });

          importedCount++;
        }
      });

      await BudgetService().checkAllBudgetLimits(db: db);

      return ImportResult(
        success: true,
        totalImported: importedCount,
        totalSkipped: skippedCount,
        categoriesCreated: categoriesCreated,
      );
    } catch (e, stack) {
      debugPrint('Error parsing JSON: $e\n$stack');
      return ImportResult(
        success: false,
        totalImported: 0,
        totalSkipped: 0,
        errorMessage: 'JSON format error: $e',
      );
    }
  }

  DateTime _parseDateTime(String dateStr) {
    if (dateStr.isEmpty) return DateTime.now();

    final iso = DateTime.tryParse(dateStr);
    if (iso != null) return iso;

    final formats = [
      'yyyy-MM-dd HH:mm:ss',
      'yyyy-MM-dd HH:mm',
      'yyyy-MM-dd',
      'dd-MM-yyyy HH:mm:ss',
      'dd-MM-yyyy',
      'dd/MM/yyyy HH:mm:ss',
      'dd/MM/yyyy',
      'MM/dd/yyyy',
    ];

    for (var fmt in formats) {
      try {
        return DateFormat(fmt).parse(dateStr);
      } catch (_) {}
    }

    return DateTime.now();
  }

  List<String> _parseCsvLine(String line) {
    final List<String> result = [];
    final StringBuffer current = StringBuffer();
    bool inQuotes = false;

    for (int i = 0; i < line.length; i++) {
      final char = line[i];

      if (char == '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
          current.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (char == ',' && !inQuotes) {
        result.add(current.toString());
        current.clear();
      } else {
        current.write(char);
      }
    }

    result.add(current.toString());
    return result;
  }
}
