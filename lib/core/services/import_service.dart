import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import '../../data/database/database_helper.dart';
import 'budget_service.dart';

class ImportResult {
  final bool success;
  final int totalImported;
  final int totalSkipped;
  final String? errorMessage;

  ImportResult({
    required this.success,
    required this.totalImported,
    required this.totalSkipped,
    this.errorMessage,
  });
}

class TransactionImportService {
  static final TransactionImportService _instance =
      TransactionImportService._internal();
  factory TransactionImportService() => _instance;
  TransactionImportService._internal();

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

  /// Parses CSV or JSON text and imports transactions into SQLite.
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

      // Identify header columns
      int dateIndex = -1;
      int amountIndex = -1;
      int merchantIndex = -1;
      int typeIndex = -1;
      int categoryIndex = -1;
      int noteIndex = -1;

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
        } else if (col.contains('category')) {
          categoryIndex = i;
        } else if (col.contains('note')) {
          noteIndex = i;
        }
      }

      final bool hasHeader = dateIndex != -1 || amountIndex != -1 || merchantIndex != -1;
      if (hasHeader) {
        startIndex = 1;
        // Fallbacks if some headers were missing
        if (dateIndex == -1) dateIndex = 0;
        if (amountIndex == -1) amountIndex = 1;
        if (merchantIndex == -1) merchantIndex = 2;
        if (typeIndex == -1) typeIndex = 3;
        if (categoryIndex == -1) categoryIndex = 4;
        if (noteIndex == -1) noteIndex = 5;
      } else {
        // Assume default Budify CSV layout: Date, Amount, Merchant, Type, Category, Note
        dateIndex = 0;
        amountIndex = 1;
        merchantIndex = 2;
        typeIndex = 3;
        categoryIndex = 4;
        noteIndex = 5;
      }

      int importedCount = 0;
      int skippedCount = 0;

      await db.transaction((txn) async {
        for (int i = startIndex; i < lines.length; i++) {
          final line = lines[i].trim();
          if (line.isEmpty) continue;

          final fields = _parseCsvLine(line);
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

          // Parse Date
          final dateStr = (dateIndex < fields.length)
              ? fields[dateIndex].replaceAll('"', '').trim()
              : '';
          final DateTime timestamp = _parseDateTime(dateStr);

          // Merchant
          final merchant = (merchantIndex < fields.length)
              ? fields[merchantIndex].replaceAll('"', '').trim()
              : 'Unknown';

          // Type
          String type = 'DEBIT';
          if (typeIndex < fields.length) {
            final t = fields[typeIndex].replaceAll('"', '').trim().toUpperCase();
            if (t.contains('CREDIT') || t.contains('INCOME')) {
              type = 'CREDIT';
            }
          }

          // Category
          String categoryName = 'Other';
          if (categoryIndex < fields.length) {
            final rawCat = fields[categoryIndex].replaceAll('"', '').trim();
            if (rawCat.isNotEmpty) categoryName = rawCat;
          }
          final int categoryId =
              categoryNameToId[categoryName.toLowerCase().trim()] ?? 6;

          // Note
          String? note;
          if (noteIndex < fields.length) {
            note = fields[noteIndex].replaceAll('"', '').trim();
            if (note.isEmpty) note = null;
          }

          // Generate hash for deduplication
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
            'is_categorized': 1,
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

      // Recalculate category budget limits after import
      await BudgetService().checkAllBudgetLimits(db: db);

      return ImportResult(
        success: true,
        totalImported: importedCount,
        totalSkipped: skippedCount,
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
          final timestampStr = item['timestamp']?.toString() ?? item['date']?.toString() ?? '';
          final timestamp = _parseDateTime(timestampStr);
          final type = (item['type']?.toString().toUpperCase() == 'CREDIT')
              ? 'CREDIT'
              : 'DEBIT';

          final catStr = item['category']?.toString() ?? '';
          int categoryId = 6;
          if (item['category_id'] != null) {
            categoryId = (item['category_id'] as num).toInt();
          } else if (catStr.isNotEmpty) {
            categoryId = categoryNameToId[catStr.toLowerCase().trim()] ?? 6;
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
      );
    } catch (e) {
      return ImportResult(
        success: false,
        totalImported: 0,
        totalSkipped: 0,
        errorMessage: 'JSON parse error: $e',
      );
    }
  }

  DateTime _parseDateTime(String dateStr) {
    if (dateStr.isEmpty) return DateTime.now();
    final direct = DateTime.tryParse(dateStr);
    if (direct != null) return direct;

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
          i++; // skip escaped quote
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
