import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/database/database_helper.dart';
import '../../data/models/category_model.dart';
import '../../data/models/transaction_model.dart';
import 'database_backup_service.dart';

/// Builds a complete CSV export containing all [transactions] plus category metadata
/// (icons, colors, favorites, and monthly limits) so re-importing into a fresh
/// device restores custom categories and budgets without falling back to "Other".
String buildTransactionsCsvContent(
  List<TransactionModel> transactions,
  List<CategoryModel> categories,
) {
  final Map<int, CategoryModel> categoryMap = {
    for (final c in categories)
      if (c.id != null) c.id!: c,
  };

  final StringBuffer csvBuffer = StringBuffer();
  csvBuffer.writeln(
    'Date,Amount,Merchant,Type,Category,Note,CategoryIcon,CategoryColor,MonthlyLimit,BudgetEnabled,IsFavorite',
  );

  for (final t in transactions) {
    final cat = categoryMap[t.categoryId];
    final categoryName = t.isCategorized ? (cat?.name ?? 'Other') : 'Uncategorized';
    final date = DateFormat('yyyy-MM-dd HH:mm:ss').format(t.timestamp);
    final amount = t.amount.toStringAsFixed(2);
    final merchant = t.merchant.replaceAll('"', '""');
    final type = t.type;
    final safeCategory = categoryName.replaceAll('"', '""');
    final note = (t.note ?? '').replaceAll('"', '""');
    final icon = (cat?.icon ?? '📦').replaceAll('"', '""');
    final color = (cat?.color ?? '0xFF9E9E9E').replaceAll('"', '""');
    final limit = (cat?.monthlyLimit != null && cat!.monthlyLimit! > 0)
        ? cat.monthlyLimit!.toStringAsFixed(2)
        : '';
    final budgetEnabled = (cat?.budgetEnabled ?? false) ? '1' : '0';
    final isFavorite = (cat?.isFavorite ?? false) ? '1' : '0';

    csvBuffer.writeln(
      '"$date","$amount","$merchant","$type","$safeCategory","$note","$icon","$color","$limit","$budgetEnabled","$isFavorite"',
    );
  }

  // Append full category definitions so categories with 0 transactions & limits are also restored
  for (final c in categories) {
    final safeName = c.name.replaceAll('"', '""');
    final safeIcon = c.icon.replaceAll('"', '""');
    final safeColor = c.color.replaceAll('"', '""');
    final limit = (c.monthlyLimit != null && c.monthlyLimit! > 0)
        ? c.monthlyLimit!.toStringAsFixed(2)
        : '';
    final budgetEnabled = c.budgetEnabled ? '1' : '0';
    final isFav = c.isFavorite ? '1' : '0';
    final isDef = c.isDefault ? '1' : '0';
    csvBuffer.writeln(
      '"[CATEGORY_BACKUP]","$safeName","$safeIcon","$safeColor","$limit","$budgetEnabled","$isFav","$isDef"',
    );
  }

  return csvBuffer.toString();
}

class MonthlyCsvBackupInfo {
  final bool enabled;
  final String? lastMonthKey;
  final String? lastSavedLocation;
  final String? lastDbSavedLocation;
  final int lastTransactionCount;
  final DateTime? lastBackupAt;

  const MonthlyCsvBackupInfo({
    required this.enabled,
    this.lastMonthKey,
    this.lastSavedLocation,
    this.lastDbSavedLocation,
    this.lastTransactionCount = 0,
    this.lastBackupAt,
  });
}

class CompleteBackupPaths {
  final String? csvPath;
  final String? dbPath;
  final String? shareableDbPath;
  final int transactionCount;
  final int categoryCount;

  const CompleteBackupPaths({
    this.csvPath,
    this.dbPath,
    this.shareableDbPath,
    this.transactionCount = 0,
    this.categoryCount = 0,
  });
}

class MonthlyCsvBackupService {
  static final MonthlyCsvBackupService _instance =
      MonthlyCsvBackupService._internal();
  factory MonthlyCsvBackupService() => _instance;
  MonthlyCsvBackupService._internal();

  static const MethodChannel _exportChannel =
      MethodChannel('com.example.budgify/public_export');

  static const String _prefEnabled = 'auto_monthly_csv_enabled';
  static const String _prefInternalMonth = 'auto_monthly_csv_internal_month';
  static const String _prefPublicMonth = 'auto_monthly_csv_public_month';
  static const String _prefLastLocation = 'auto_monthly_csv_last_location';
  static const String _prefLastDbLocation = 'auto_monthly_db_last_location';
  static const String _prefLastTxCount = 'auto_monthly_csv_last_tx_count';
  static const String _prefLastTimestamp = 'auto_monthly_csv_last_timestamp';

  bool _isRunning = false;

  Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefEnabled) ?? true; // Enabled by default
  }

  Future<void> setEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefEnabled, enabled);
  }

  Future<MonthlyCsvBackupInfo> getBackupInfo() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool(_prefEnabled) ?? true;
    final month = prefs.getString(_prefPublicMonth) ??
        prefs.getString(_prefInternalMonth);
    final location = prefs.getString(_prefLastLocation);
    final dbLocation = prefs.getString(_prefLastDbLocation);
    final txCount = prefs.getInt(_prefLastTxCount) ?? 0;
    final tsStr = prefs.getString(_prefLastTimestamp);
    return MonthlyCsvBackupInfo(
      enabled: enabled,
      lastMonthKey: month,
      lastSavedLocation: location,
      lastDbSavedLocation: dbLocation,
      lastTransactionCount: txCount,
      lastBackupAt: tsStr != null ? DateTime.tryParse(tsStr) : null,
    );
  }

  /// Creates an uninstall-proof complete backup of both `.db` (full SQLite DB)
  /// and `.csv` (transactions + categories + limits) directly in public
  /// device storage (`Downloads/TRACKit/`), plus internal app archive.
  Future<CompleteBackupPaths> createCompleteBackupNow({
    bool allowPublicExport = true,
  }) async {
    final now = DateTime.now();
    final tag = DateFormat('yyyyMMdd_HHmmss').format(now);
    final dbHelper = DatabaseHelper();
    final db = await dbHelper.database;
    final transactions = await dbHelper.getTransactions();
    final categories = await dbHelper.getCategories();

    final csvContent = buildTransactionsCsvContent(transactions, categories);
    final csvFileName = 'trackit_full_backup_$tag.csv';
    final dbFileName = 'trackit_full_backup_$tag.db';

    String? savedCsvPath;
    String? savedDbPath;

    // 1. Verified SQLite .db snapshot (internal + public Downloads/TRACKit/)
    final internalDbPath = await DatabaseBackupService().createVerifiedBackup(
      db,
      db.path,
      force: true,
    );
    savedDbPath = internalDbPath;

    // 2. Internal CSV copy
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final csvDir = Directory(p.join(docsDir.path, 'trackit_csv_backups'));
      if (!await csvDir.exists()) {
        await csvDir.create(recursive: true);
      }
      final internalCsvFile = File(p.join(csvDir.path, csvFileName));
      await internalCsvFile.writeAsString(csvContent);
      savedCsvPath = internalCsvFile.path;
    } catch (e) {
      debugPrint('MonthlyCsvBackupService: Internal CSV write failed: $e');
    }

    // 3. Public Downloads/TRACKit/ copies (survives app uninstall)
    if (allowPublicExport && Platform.isAndroid) {
      try {
        final pubCsv = await _exportChannel.invokeMethod<String>(
          'saveCsvToDownloads',
          <String, dynamic>{
            'fileName': csvFileName,
            'content': csvContent,
          },
        );
        if (pubCsv != null && pubCsv.isNotEmpty) {
          savedCsvPath = pubCsv;
        }
      } catch (e) {
        debugPrint('Public CSV export skipped: $e');
      }

      if (internalDbPath != null) {
        try {
          final dbBytes = await File(internalDbPath).readAsBytes();
          final pubDb = await _exportChannel.invokeMethod<String>(
            'saveFileToDownloads',
            <String, dynamic>{
              'fileName': dbFileName,
              'mimeType': 'application/octet-stream',
              'bytes': dbBytes,
            },
          );
          if (pubDb != null && pubDb.isNotEmpty) {
            savedDbPath = pubDb;
          }
        } catch (e) {
          debugPrint('Public DB export skipped: $e');
        }
      }
    }

    final prefs = await SharedPreferences.getInstance();
    if (savedCsvPath != null) {
      await prefs.setString(_prefLastLocation, savedCsvPath);
    }
    if (savedDbPath != null) {
      await prefs.setString(_prefLastDbLocation, savedDbPath);
    }
    await prefs.setInt(_prefLastTxCount, transactions.length);
    await prefs.setString(_prefLastTimestamp, now.toIso8601String());

    return CompleteBackupPaths(
      csvPath: savedCsvPath,
      dbPath: savedDbPath,
      shareableDbPath: internalDbPath,
      transactionCount: transactions.length,
      categoryCount: categories.length,
    );
  }

  /// Automatically backs up all transactions & categories once per calendar month
  /// in BOTH `.csv` (`trackit_backup_YYYY_MM.csv`) and `.db` (`trackit_db_YYYY_MM.db`)
  /// inside internal archive + public `Downloads/TRACKit/`.
  Future<String?> runMonthlyBackupIfNeeded({
    bool allowPublicExport = true,
    bool forceNewFile = false,
  }) async {
    if (_isRunning) return null;
    _isRunning = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      final enabled = prefs.getBool(_prefEnabled) ?? true;
      if (!enabled && !forceNewFile) return null;

      final now = DateTime.now();
      final monthKey =
          '${now.year}_${now.month.toString().padLeft(2, '0')}';

      final lastInternalMonth = prefs.getString(_prefInternalMonth);
      final lastPublicMonth = prefs.getString(_prefPublicMonth);

      final bool needInternal = forceNewFile || lastInternalMonth != monthKey;
      final bool needPublic =
          allowPublicExport && (forceNewFile || lastPublicMonth != monthKey);

      if (!needInternal && !needPublic) {
        return null;
      }

      final dbHelper = DatabaseHelper();
      final db = await dbHelper.database;
      final transactions = await dbHelper.getTransactions();
      final categories = await dbHelper.getCategories();
      if (transactions.isEmpty && categories.isEmpty) {
        return null;
      }

      final csvContent = buildTransactionsCsvContent(transactions, categories);

      final String suffix = forceNewFile
          ? '${monthKey}_${DateFormat('dd_HHmmss').format(now)}'
          : monthKey;
      final String csvFileName = 'trackit_backup_$suffix.csv';
      final String dbFileName = 'trackit_db_$suffix.db';

      String? savedLocation;
      String? savedDbLocation;
      String? internalDbPath;

      // 1. Always maintain internal CSV & verified DB archive
      if (needInternal || needPublic) {
        internalDbPath = await DatabaseBackupService().createVerifiedBackup(
          db,
          db.path,
          force: needInternal,
        );
        savedDbLocation = internalDbPath;
      }

      if (needInternal) {
        try {
          final docsDir = await getApplicationDocumentsDirectory();
          final csvDir = Directory(p.join(docsDir.path, 'trackit_csv_backups'));
          if (!await csvDir.exists()) {
            await csvDir.create(recursive: true);
          }
          final internalFile = File(p.join(csvDir.path, csvFileName));
          await internalFile.writeAsString(csvContent);
          if (!forceNewFile) {
            await prefs.setString(_prefInternalMonth, monthKey);
          }
          savedLocation = internalFile.path;
        } catch (e) {
          debugPrint('MonthlyCsvBackupService: Internal write failed: $e');
        }
      }

      // 2. Write uninstall-safe CSV + DB copies into public Downloads/TRACKit/
      if (needPublic && Platform.isAndroid) {
        bool publicCsvOk = false;
        try {
          final publicPath = await _exportChannel.invokeMethod<String>(
            'saveCsvToDownloads',
            <String, dynamic>{
              'fileName': csvFileName,
              'content': csvContent,
            },
          );
          if (publicPath != null && publicPath.isNotEmpty) {
            savedLocation = publicPath;
            publicCsvOk = true;
          }
        } catch (e) {
          debugPrint('MonthlyCsvBackupService: Public Downloads CSV skipped: $e');
        }

        if (internalDbPath != null) {
          try {
            final dbBytes = await File(internalDbPath).readAsBytes();
            final publicDbPath = await _exportChannel.invokeMethod<String>(
              'saveFileToDownloads',
              <String, dynamic>{
                'fileName': dbFileName,
                'mimeType': 'application/octet-stream',
                'bytes': dbBytes,
              },
            );
            if (publicDbPath != null && publicDbPath.isNotEmpty) {
              savedDbLocation = publicDbPath;
            }
          } catch (e) {
            debugPrint('MonthlyCsvBackupService: Public Downloads DB skipped: $e');
          }
        }

        if (publicCsvOk && !forceNewFile) {
          await prefs.setString(_prefPublicMonth, monthKey);
        }
      }

      if (savedLocation != null) {
        await prefs.setString(_prefLastLocation, savedLocation);
        if (savedDbLocation != null) {
          await prefs.setString(_prefLastDbLocation, savedDbLocation);
        }
        await prefs.setInt(_prefLastTxCount, transactions.length);
        await prefs.setString(_prefLastTimestamp, now.toIso8601String());
      }

      return savedLocation;
    } catch (e) {
      debugPrint('MonthlyCsvBackupService: Error running monthly backup: $e');
      return null;
    } finally {
      _isRunning = false;
    }
  }
}
