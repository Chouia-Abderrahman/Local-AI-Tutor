import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;

import '../db/database.dart';

/// What a backup file says about itself.
class BackupManifest {
  const BackupManifest({
    required this.schemaVersion,
    required this.appVersion,
    required this.createdAt,
    required this.documents,
    required this.questions,
  });

  factory BackupManifest.fromJson(Map<String, Object?> json) => BackupManifest(
    schemaVersion: json['schemaVersion'] as int,
    appVersion: '${json['appVersion']}',
    createdAt: DateTime.parse(json['createdAt'] as String),
    documents: json['documents'] as int? ?? 0,
    questions: json['questions'] as int? ?? 0,
  );

  final int schemaVersion;
  final String appVersion;
  final DateTime createdAt;
  final int documents;
  final int questions;

  Map<String, Object?> toJson() => {
    'app': 'Local AI Tutor',
    'format': Backups.format,
    'schemaVersion': schemaVersion,
    'appVersion': appVersion,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'documents': documents,
    'questions': questions,
  };
}

/// A backup that can't be read or restored, with a reason to show.
class BackupException implements Exception {
  const BackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Backups of everything the user made: the database (documents' text,
/// questions, study progress, conversations, settings) and the imported
/// files. AI models are left out; they are large and can be downloaded
/// again.
///
/// A backup is a zip of `manifest.json`, the database and `documents/`. A
/// restore is unpacked next to the live data and swapped in on the next
/// launch, before the database opens ([applyPending]).
class Backups {
  Backups({required this.db, required this.supportDir});

  static const format = 1;
  static const databaseFile = 'study_assistant.sqlite';
  static const _manifestFile = 'manifest.json';
  static const _pendingDir = 'restore_pending';
  static const _readyMarker = 'ready';

  /// Settings that belong to this phone, not to the data: which model files
  /// it has and how they run, and where its backups go. A restore keeps
  /// this phone's values.
  static const deviceSettings = [
    'active_model_path',
    'model_backend',
    'model_load_in_progress',
    'backend_bench_run',
    'backup_interval',
    'backup_last',
    'backup_folder',
  ];

  final AppDatabase db;

  /// Where the app keeps its database and `documents/`.
  final Directory supportDir;

  Directory get _documentsDir =>
      Directory(p.join(supportDir.path, 'documents'));

  /// "local-ai-tutor-2026-12-06-0930.zip".
  static String fileName(DateTime at) {
    String two(int n) => n.toString().padLeft(2, '0');
    return 'local-ai-tutor-${at.year}-${two(at.month)}-${two(at.day)}-'
        '${two(at.hour)}${two(at.minute)}.zip';
  }

  /// Writes a backup of everything to [zipPath].
  Future<BackupManifest> write(
    String zipPath, {
    required String appVersion,
    DateTime? now,
  }) async {
    final work = await Directory(
      p.join(supportDir.path, 'backup_work'),
    ).create(recursive: true);
    try {
      final snapshot = p.join(work.path, databaseFile);
      final old = File(snapshot);
      if (old.existsSync()) await old.delete();
      // A consistent copy of the open database, compacted.
      await db.customStatement('VACUUM INTO ?', [snapshot]);
      final manifest = BackupManifest(
        schemaVersion: db.schemaVersion,
        appVersion: appVersion,
        createdAt: now ?? DateTime.now(),
        documents: await _count('documents'),
        questions: await _count('questions'),
      );
      final manifestPath = p.join(work.path, _manifestFile);
      await File(manifestPath).writeAsString(jsonEncode(manifest.toJson()));
      final documents = _documentsDir.path;
      await File(zipPath).parent.create(recursive: true);
      // Imported files can be large: zip them off the UI thread.
      await Isolate.run(() {
        final zip = ZipFileEncoder()..create(zipPath);
        zip
          ..addFileSync(File(manifestPath), _manifestFile)
          ..addFileSync(File(snapshot), databaseFile);
        final dir = Directory(documents);
        if (dir.existsSync()) zip.addDirectorySync(dir);
        zip.closeSync();
      });
      return manifest;
    } finally {
      await work.delete(recursive: true);
    }
  }

  Future<int> _count(String table) async {
    final row = await db
        .customSelect('SELECT COUNT(*) AS n FROM $table')
        .getSingle();
    return row.read<int>('n');
  }

  /// Reads the manifest of the backup at [zipPath] without unpacking it.
  static Future<BackupManifest> peek(String zipPath) async {
    final json = await Isolate.run(() {
      final input = InputFileStream(zipPath);
      try {
        final archive = ZipDecoder().decodeStream(input);
        final entry = archive.findFile(_manifestFile);
        if (entry == null) return null;
        return utf8.decode(entry.content);
      } on Object {
        return null;
      } finally {
        input.closeSync();
      }
    });
    if (json == null) {
      throw const BackupException('This file is not a Local AI Tutor backup.');
    }
    try {
      return BackupManifest.fromJson(
        Map<String, Object?>.from(jsonDecode(json) as Map),
      );
    } on Object {
      throw const BackupException('This backup is damaged.');
    }
  }

  /// Unpacks the backup at [zipPath] and readies it to replace this phone's
  /// data on the next launch.
  Future<BackupManifest> stageRestore(String zipPath) async {
    final manifest = await peek(zipPath);
    if (manifest.schemaVersion > db.schemaVersion) {
      throw const BackupException(
        'This backup was made by a newer version of the app. Update the app, '
        'then restore it.',
      );
    }
    final pending = Directory(p.join(supportDir.path, _pendingDir));
    if (pending.existsSync()) await pending.delete(recursive: true);
    await pending.create(recursive: true);
    try {
      await extractFileToDisk(zipPath, pending.path);
      final staged = File(p.join(pending.path, databaseFile));
      if (!staged.existsSync()) {
        throw const BackupException('This backup has no data in it.');
      }
      final copy = AppDatabase(NativeDatabase(staged));
      try {
        // Opening it brings an older backup up to this version's tables.
        await copy.customSelect('SELECT 1').get();
        await _adapt(copy);
      } finally {
        await copy.close();
      }
      await File(p.join(pending.path, _readyMarker)).writeAsString('');
      return manifest;
    } on Object {
      if (pending.existsSync()) await pending.delete(recursive: true);
      rethrow;
    }
  }

  /// Points the restored data at this phone: imported files live in this
  /// app's folder, model files it doesn't have are forgotten, and this
  /// phone's own settings are kept.
  Future<void> _adapt(AppDatabase copy) async {
    await copy.transaction(() async {
      for (final doc in await copy.select(copy.documents).get()) {
        final source = doc.sourcePath;
        final model = doc.modelPath;
        await (copy.update(
          copy.documents,
        )..where((d) => d.id.equals(doc.id))).write(
          DocumentsCompanion(
            sourcePath: Value(
              source == null
                  ? null
                  : p.join(_documentsDir.path, p.basename(source)),
            ),
            modelPath: Value(
              model != null && File(model).existsSync() ? model : null,
            ),
          ),
        );
      }
      for (final thread in await copy.select(copy.chatThreads).get()) {
        final model = thread.modelPath;
        if (model != null && !File(model).existsSync()) {
          await (copy.update(copy.chatThreads)
                ..where((t) => t.id.equals(thread.id)))
              .write(const ChatThreadsCompanion(modelPath: Value(null)));
        }
      }
      for (final key in deviceSettings) {
        await copy.setSetting(key, await db.getSetting(key));
      }
    });
  }

  /// True when a restore is waiting for the next launch.
  bool get hasPending =>
      File(p.join(supportDir.path, _pendingDir, _readyMarker)).existsSync();

  /// Drops a restore that hasn't been applied yet.
  Future<void> cancelPending() async {
    final pending = Directory(p.join(supportDir.path, _pendingDir));
    if (pending.existsSync()) await pending.delete(recursive: true);
  }

  /// Swaps in a staged restore. Call at launch, before the database opens.
  /// Returns whether one was applied.
  static Future<bool> applyPending(Directory supportDir) async {
    final pending = Directory(p.join(supportDir.path, _pendingDir));
    if (!File(p.join(pending.path, _readyMarker)).existsSync()) return false;
    final live = p.join(supportDir.path, databaseFile);
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      final file = File('$live$suffix');
      if (file.existsSync()) await file.delete();
    }
    await File(p.join(pending.path, databaseFile)).rename(live);
    final documents = Directory(p.join(supportDir.path, 'documents'));
    if (documents.existsSync()) await documents.delete(recursive: true);
    final restored = Directory(p.join(pending.path, 'documents'));
    if (restored.existsSync()) await restored.rename(documents.path);
    await pending.delete(recursive: true);
    return true;
  }

  /// Deletes all but the newest [keep] backups in [folder].
  static Future<void> prune(Directory folder, {int keep = 5}) async {
    if (!folder.existsSync()) return;
    final backups =
        folder
            .listSync()
            .whereType<File>()
            .where(
              (f) =>
                  p.basename(f.path).startsWith('local-ai-tutor-') &&
                  f.path.endsWith('.zip'),
            )
            .toList()
          // The name holds the date, so name order is age order.
          ..sort((a, b) => b.path.compareTo(a.path));
    for (final old in backups.skip(keep)) {
      try {
        await old.delete();
      } on FileSystemException {
        // A backup made by an earlier install of the app may not be ours to
        // delete any more (Android); leave it.
      }
    }
  }
}
