import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

class DatabaseIntegrityReport {
  final int transactionCount;
  final int categoryCount;
  final double totalDebitAmount;
  final String? latestBackupPath;
  final bool backupVerified;

  const DatabaseIntegrityReport({
    required this.transactionCount,
    required this.categoryCount,
    required this.totalDebitAmount,
    this.latestBackupPath,
    this.backupVerified = false,
  });
}

class DatabaseBackupService {
  static final DatabaseBackupService _instance = DatabaseBackupService._internal();
  factory DatabaseBackupService() => _instance;
  DatabaseBackupService._internal();

  static const int _maxBackups = 5;

  Future<Directory?> getBackupDirectory() async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final backupDir = Directory(p.join(docsDir.path, 'trackit_db_backups'));
      if (!await backupDir.exists()) {
        await backupDir.create(recursive: true);
      }
      return backupDir;
    } catch (e) {
      debugPrint('DatabaseBackupService: Could not resolve backup directory: $e');
      return null;
    }
  }

  /// Creates a consistent, verified backup of [db] if [dbPath] exists on disk.
  /// Never deletes or overwrites the active database or the only existing backup.
  Future<String?> createVerifiedBackup(Database db, String dbPath, {bool force = false}) async {
    try {
      final sourceFile = File(dbPath);
      if (!await sourceFile.exists()) return null;

      final backupDir = await getBackupDirectory();
      if (backupDir == null) return null;

      final todayTag = DateFormat('yyyyMMdd').format(DateTime.now());
      final existingBackups = await _listBackupFiles(backupDir);

      if (!force) {
        final alreadyBackedUpToday = existingBackups.any(
          (f) => p.basename(f.path).contains('budgify_v4_$todayTag'),
        );
        if (alreadyBackedUpToday) {
          return existingBackups.last.path;
        }
      }

      // Check source counts before creating snapshot
      final sourceCounts = await _readCounts(db);

      final timestampTag = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final finalBackupPath = p.join(backupDir.path, 'budgify_v4_$timestampTag.db');
      final tempBackupPath = '$finalBackupPath.tmp';
      final tempFile = File(tempBackupPath);
      if (await tempFile.exists()) {
        await tempFile.delete();
      }

      bool vacuumSucceeded = false;
      try {
        final escapedPath = tempBackupPath.replaceAll("'", "''");
        await db.execute("VACUUM INTO '$escapedPath'");
        vacuumSucceeded = await tempFile.exists() && await tempFile.length() > 0;
      } catch (e) {
        debugPrint('VACUUM INTO unsupported or skipped ($e), using checkpoint copy.');
      }

      if (!vacuumSucceeded) {
        try {
          await db.rawQuery('PRAGMA wal_checkpoint(FULL)');
        } catch (_) {}
        await sourceFile.copy(tempBackupPath);
      }

      // Verify the backup can be opened and matches counts before committing
      final verified = await _verifyBackupFile(tempBackupPath, sourceCounts);
      if (!verified) {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
        debugPrint('DatabaseBackupService: Backup verification failed, aborting swap.');
        return null;
      }

      await tempFile.rename(finalBackupPath);
      await _pruneOldBackups(backupDir);
      debugPrint('DatabaseBackupService: Verified backup created at $finalBackupPath');
      return finalBackupPath;
    } catch (e) {
      debugPrint('DatabaseBackupService: Backup failed safely: $e');
      return null;
    }
  }

  Future<DatabaseIntegrityReport> verifyDatabaseIntegrity(Database db) async {
    final counts = await _readCounts(db);
    String? latestBackup;
    bool backupOk = false;

    final backupDir = await getBackupDirectory();
    if (backupDir != null) {
      final backups = await _listBackupFiles(backupDir);
      if (backups.isNotEmpty) {
        latestBackup = backups.last.path;
        backupOk = await _verifyBackupFile(latestBackup, counts);
      }
    }

    return DatabaseIntegrityReport(
      transactionCount: counts['transactions'] ?? 0,
      categoryCount: counts['categories'] ?? 0,
      totalDebitAmount: (counts['debit_sum'] as num?)?.toDouble() ?? 0.0,
      latestBackupPath: latestBackup,
      backupVerified: backupOk,
    );
  }

  Future<Map<String, dynamic>> _readCounts(Database db) async {
    final txRes = await db.rawQuery('SELECT COUNT(*) as c FROM transactions');
    final catRes = await db.rawQuery('SELECT COUNT(*) as c FROM categories');
    final sumRes = await db.rawQuery(
      "SELECT COALESCE(SUM(amount), 0) as s FROM transactions WHERE type = 'DEBIT'",
    );
    return {
      'transactions': (txRes.first['c'] as num?)?.toInt() ?? 0,
      'categories': (catRes.first['c'] as num?)?.toInt() ?? 0,
      'debit_sum': (sumRes.first['s'] as num?)?.toDouble() ?? 0.0,
    };
  }

  Future<bool> _verifyBackupFile(String path, Map<String, dynamic> expected) async {
    Database? backupDb;
    try {
      final file = File(path);
      if (!await file.exists() || await file.length() == 0) return false;
      backupDb = await openReadOnlyDatabase(path);
      final actual = await _readCounts(backupDb);
      final bool txMatch = actual['transactions'] == expected['transactions'];
      final bool catMatch = actual['categories'] == expected['categories'];
      return txMatch && catMatch;
    } catch (e) {
      debugPrint('DatabaseBackupService: Verify error for $path: $e');
      return false;
    } finally {
      await backupDb?.close();
    }
  }

  Future<List<File>> _listBackupFiles(Directory dir) async {
    if (!await dir.exists()) return [];
    final entities = await dir.list().toList();
    final files = entities
        .whereType<File>()
        .where((f) => f.path.endsWith('.db') && !f.path.endsWith('.tmp'))
        .toList();
    files.sort((a, b) => a.path.compareTo(b.path));
    return files;
  }

  Future<void> _pruneOldBackups(Directory dir) async {
    final files = await _listBackupFiles(dir);
    if (files.length <= _maxBackups) return;
    final toDelete = files.length - _maxBackups;
    for (int i = 0; i < toDelete; i++) {
      try {
        await files[i].delete();
      } catch (_) {}
    }
  }
}
