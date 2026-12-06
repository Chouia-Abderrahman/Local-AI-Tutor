import 'package:drift/drift.dart';
import 'package:pdf_study_assistant/core/db/database.dart';

/// Adds a document with one section, one passage and [facts] facts, each
/// with one question of every type in [types]. Returns the document id.
Future<int> seedDocument(
  AppDatabase db, {
  String title = 'Bio',
  String? sourcePath,
  int facts = 1,
  List<String> types = const ['mcq', 'flashcard', 'cloze'],
}) async {
  final documentId = await db
      .into(db.documents)
      .insert(
        DocumentsCompanion.insert(
          title: title,
          sha256: 'x',
          sourcePath: Value(sourcePath),
          status: const Value('ready'),
        ),
      );
  final sectionId = await db
      .into(db.sections)
      .insert(
        SectionsCompanion.insert(
          documentId: documentId,
          title: 'Cells',
          level: 1,
          ord: 0,
          pageStart: 1,
          pageEnd: 1,
        ),
      );
  final chunkId = await db
      .into(db.chunks)
      .insert(
        ChunksCompanion.insert(
          documentId: documentId,
          sectionId: sectionId,
          ord: 0,
          body: 'Mitochondria make energy for the cell.',
          headingPath: 'Cells',
          pageStart: 1,
          pageEnd: 1,
          tokenEstimate: 10,
          sha256: 'y',
        ),
      );
  for (var i = 0; i < facts; i++) {
    final factId = await db
        .into(db.facts)
        .insert(
          FactsCompanion.insert(
            documentId: documentId,
            chunkId: chunkId,
            sectionId: sectionId,
            statement: 'Fact $i',
            quote: 'Mitochondria make energy',
            quoteStart: 0,
            quoteEnd: 24,
            keyTerm: 'energy',
          ),
        );
    for (final type in types) {
      await db
          .into(db.questions)
          .insert(
            QuestionsCompanion.insert(
              factId: factId,
              type: type,
              depth: 'recall',
              prompt: '$type $i?',
              answer: 'answer',
              quality: 'standard',
              modelId: 'test',
              promptVersion: 1,
            ),
          );
    }
  }
  return documentId;
}
