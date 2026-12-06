import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_study_assistant/core/db/database.dart';
import 'package:pdf_study_assistant/core/db/library_repository.dart';

import '../support/seed.dart';

void main() {
  test('counts active questions per document and type', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = LibraryRepository(db);
    final bio = await seedDocument(db, facts: 2);
    final law = await seedDocument(
      db,
      title: 'Law',
      types: const ['mcq', 'mcq'],
    );
    final empty = await seedDocument(db, title: 'Empty', facts: 0);
    // A retired question isn't counted.
    await (db.update(db.questions)..where((q) => q.prompt.equals('cloze 1?')))
        .write(const QuestionsCompanion(status: Value('retired')));

    final counts = await repo.watchQuestionTypes().first;
    expect(counts[bio], {'mcq': 2, 'flashcard': 2, 'cloze': 1});
    expect(counts[law], {'mcq': 2});
    expect(counts[empty], isNull);
  });
}
