import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_study_assistant/core/backup/backup.dart';
import 'package:pdf_study_assistant/core/db/database.dart';

import '../support/seed.dart';

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('backup_test');
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  /// An app's support folder with a file-backed database.
  Future<(Directory, AppDatabase)> phone(String name) async {
    final support = await Directory(p.join(root.path, name)).create();
    final db = AppDatabase(
      NativeDatabase(File(p.join(support.path, Backups.databaseFile))),
    );
    return (support, db);
  }

  test('a backup restores everything on another phone', () async {
    // Phone A: a document with its file, questions and settings.
    final (supportA, dbA) = await phone('a');
    final docsA = await Directory(p.join(supportA.path, 'documents')).create();
    final pdf = File(p.join(docsA.path, 'abc.pdf'))..writeAsStringSync('%PDF');
    final documentId = await seedDocument(dbA, sourcePath: pdf.path, facts: 2);
    await dbA.setSetting('theme_mode', 'dark');
    await dbA.setSetting('active_model_path', '/a/models/big.gguf');
    final zip = p.join(root.path, 'out', Backups.fileName(DateTime(2026)));
    final written = await Backups(
      db: dbA,
      supportDir: supportA,
    ).write(zip, appVersion: '0.9.0');
    await dbA.close();
    expect(written.documents, 1);
    expect(written.questions, 6);

    final peeked = await Backups.peek(zip);
    expect(peeked.schemaVersion, dbA.schemaVersion);
    expect(peeked.questions, 6);

    // Phone B: its own data, and its own model.
    final (supportB, dbB) = await phone('b');
    await seedDocument(dbB, title: 'Old', facts: 1);
    await dbB.setSetting('active_model_path', '/b/models/small.gguf');
    final backups = Backups(db: dbB, supportDir: supportB);
    await backups.stageRestore(zip);
    expect(backups.hasPending, isTrue);
    await dbB.close();

    expect(await Backups.applyPending(supportB), isTrue);
    expect(await Backups.applyPending(supportB), isFalse);

    final restored = AppDatabase(
      NativeDatabase(File(p.join(supportB.path, Backups.databaseFile))),
    );
    addTearDown(restored.close);
    final docs = await restored.select(restored.documents).get();
    expect(docs.map((d) => d.title), ['Bio']);
    expect(docs.single.id, documentId);
    // The file is in this phone's folder and the row points at it.
    expect(
      docs.single.sourcePath,
      p.join(supportB.path, 'documents', 'abc.pdf'),
    );
    expect(File(docs.single.sourcePath!).readAsStringSync(), '%PDF');
    expect(await restored.select(restored.questions).get(), hasLength(6));
    // Settings come along, except this phone's model.
    expect(await restored.getSetting('theme_mode'), 'dark');
    expect(
      await restored.getSetting('active_model_path'),
      '/b/models/small.gguf',
    );
    // The search index was rebuilt with the rows.
    final hits = await restored
        .customSelect(
          "SELECT rowid FROM chunks_fts WHERE chunks_fts MATCH 'mitochondria'",
        )
        .get();
    expect(hits, hasLength(1));
  });

  test('refuses files that are not backups, or from a newer app', () async {
    final (support, db) = await phone('c');
    addTearDown(db.close);
    final backups = Backups(db: db, supportDir: support);

    final notZip = File(p.join(root.path, 'notes.zip'))
      ..writeAsStringSync('hi');
    await expectLater(
      backups.stageRestore(notZip.path),
      throwsA(isA<BackupException>()),
    );

    final newer = p.join(root.path, 'newer.zip');
    final zip = ZipFileEncoder()..create(newer);
    zip.addArchiveFile(
      ArchiveFile.string(
        'manifest.json',
        jsonEncode({
          'schemaVersion': db.schemaVersion + 1,
          'appVersion': '9.9.9',
          'createdAt': DateTime(2026).toIso8601String(),
        }),
      ),
    );
    zip.closeSync();
    await expectLater(
      backups.stageRestore(newer),
      throwsA(
        isA<BackupException>().having(
          (e) => e.message,
          'message',
          contains('newer version'),
        ),
      ),
    );
    expect(backups.hasPending, isFalse);
  });

  test('keeps the newest backups', () async {
    final folder = await Directory(p.join(root.path, 'auto')).create();
    for (var day = 1; day <= 8; day++) {
      File(
        p.join(folder.path, Backups.fileName(DateTime(2026, 11, day))),
      ).writeAsStringSync('');
    }
    File(p.join(folder.path, 'mine.zip')).writeAsStringSync('');
    await Backups.prune(folder, keep: 5);
    final left = folder.listSync().map((f) => p.basename(f.path)).toList()
      ..sort();
    expect(left, [
      'local-ai-tutor-2026-11-04-0000.zip',
      'local-ai-tutor-2026-11-05-0000.zip',
      'local-ai-tutor-2026-11-06-0000.zip',
      'local-ai-tutor-2026-11-07-0000.zip',
      'local-ai-tutor-2026-11-08-0000.zip',
      'mine.zip',
    ]);
  });
}
