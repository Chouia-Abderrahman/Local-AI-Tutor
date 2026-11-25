import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_study_assistant/core/db/database.dart';
import 'package:pdf_study_assistant/core/generate/external_ai.dart';
import 'package:pdf_study_assistant/core/generate/generation_repository.dart';
import 'package:pdf_study_assistant/core/ingest/importer.dart';

const _osmosis =
    'Osmosis moves water across selectively permeable membranes through the '
    'cell wall of plants.';
const _hypotonic =
    'Hypotonic solutions make animal cells swell and sometimes burst.';

void main() {
  late AppDatabase db;
  late Directory storage;
  late GenerationRepository repo;
  late int documentId;
  late int chunkId;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    storage = Directory.systemTemp.createTempSync('external');
    repo = GenerationRepository(db);
    final notes = File('${storage.path}/notes.md')
      ..writeAsStringSync('# Cells\n\n$_osmosis $_hypotonic\n');
    documentId = (await DocumentImporter(
      db: db,
      storageDir: storage,
      extractPdf: (path, {required title, onProgress}) =>
          throw UnimplementedError(),
    ).importFile(notes.path)).documentId;
    chunkId = (await repo.studyChunks(documentId, null)).single.id;
  });

  tearDown(() async {
    await db.close();
    storage.deleteSync(recursive: true);
  });

  Map<String, Object?> fact({
    required String quote,
    required String term,
    Map<String, Object?>? mc,
  }) => {
    'quote': quote,
    'statement': quote,
    'key_term': term,
    'importance': 2,
    'front': 'What do hypotonic solutions do to animal cells?',
    'back': 'They make them swell',
    'multiple_choice': ?mc,
  };

  Map<String, Object?> mcq(String q, String a) => {
    'question': q,
    'answer': a,
    'distractors': ['It dries them out', 'It freezes them', 'It colours them'],
    'explanation': 'The passage says so.',
  };

  test('the prompt carries the passages and the answer shape', () async {
    final passages = [
      for (final c in await repo.studyChunks(documentId, null))
        (await repo.passage(c.id)).$1,
    ];
    final parts = exportParts(passages);
    expect(parts, hasLength(1));
    expect(parts.single.prompt, contains('=== PASSAGE id=$chunkId ==='));
    expect(parts.single.prompt, contains(_hypotonic));
    expect(parts.single.prompt, contains('"passages"'));
    // Tiny parts split.
    expect(exportParts(passages + passages, tokensPerPart: 1), hasLength(2));
  });

  test('a pasted answer is checked, then stored', () async {
    final answer = jsonEncode({
      'passages': [
        {
          'id': chunkId,
          'facts': [
            fact(
              quote: _hypotonic,
              term: 'burst',
              mc: mcq(
                'What do hypotonic solutions do to animal cells?',
                'Make them swell',
              ),
            ),
            // Not on the page: refused.
            fact(quote: 'Mitochondria make ATP in every cell.', term: 'ATP'),
          ],
        },
      ],
    });
    // Chat replies wrap the JSON in a fence and some chatter.
    final summary = await importExternalAnswer(
      repo: repo,
      documentId: documentId,
      text: 'Sure! Here you go:\n```json\n$answer\n```\nAnything else?',
    );
    expect(summary.problem, isNull);
    expect(summary.passages, 1);
    expect(summary.facts, 1);
    expect(summary.rejected, greaterThan(0));

    final questions = await db.select(db.questions).get();
    expect(questions.map((q) => q.type).toSet(), {'cloze', 'flashcard', 'mcq'});
    expect(questions.every((q) => q.modelId == externalModelId), isTrue);
    final mcqRow = questions.firstWhere((q) => q.type == 'mcq');
    expect(mcqRow.answer, 'Make them swell');
    expect(jsonDecode(mcqRow.distractorsJson!), hasLength(3));
    expect(await db.select(db.rejections).get(), isNotEmpty);

    // A second import of the same passage is left alone.
    final again = await importExternalAnswer(
      repo: repo,
      documentId: documentId,
      text: answer,
    );
    expect(again.passages, 0);
    expect(again.skipped, 1);
    expect(again.problem, isNotNull);
  });

  test('more questions for a passage that already has some', () async {
    await importExternalAnswer(
      repo: repo,
      documentId: documentId,
      text: jsonEncode({
        'passages': [
          {
            'id': chunkId,
            'facts': [
              fact(
                quote: _hypotonic,
                term: 'burst',
                mc: mcq(
                  'What do hypotonic solutions do to animal cells?',
                  'Make them swell',
                ),
              ),
            ],
          },
        ],
      }),
    );
    final before = await db.select(db.questions).get();
    final factId = (await db.select(db.facts).get()).single.id;

    final more = await morePassages(repo, [chunkId]);
    expect(more.single.facts.single.id, factId);
    expect(more.single.facts.single.blanked, ['burst']);
    final prompt = exportMoreParts(more).single.prompt;
    expect(prompt, contains('fact $factId'));
    expect(prompt, contains('Already asked'));

    final summary = await importExternalAnswer(
      repo: repo,
      documentId: documentId,
      text: jsonEncode({
        'passages': [
          {
            'id': chunkId,
            'more': [
              {
                'fact': factId,
                'multiple_choice': {
                  'question': 'Which cells can burst in such a solution?',
                  'answer': 'Animal cells',
                  'distractors': ['Seeds', 'Crystals', 'Pebbles'],
                  'explanation': 'The passage says so.',
                },
                'flashcard': {
                  'front': 'What can happen to animal cells that swell?',
                  'back': 'They can burst',
                },
                'blank': 'swell',
              },
              // Not a fact of this passage: ignored.
              {'fact': 99999, 'blank': 'water'},
            ],
          },
        ],
      }),
    );
    expect(summary.problem, isNull);
    expect(summary.passages, 1);
    expect(summary.questions, 3);

    final after = await db.select(db.questions).get();
    expect(after, hasLength(before.length + 3));
    // The old questions stay.
    expect(after.map((q) => q.id), containsAll(before.map((q) => q.id)));
    expect(after.where((q) => q.type == 'cloze').map((q) => q.answer), {
      'burst',
      'swell',
    });
  });

  test('bad answers say what is wrong', () async {
    final none = await importExternalAnswer(
      repo: repo,
      documentId: documentId,
      text: 'I cannot help with that.',
    );
    expect(none.problem, contains('No JSON'));
    final wrongDocument = await importExternalAnswer(
      repo: repo,
      documentId: documentId,
      text: jsonEncode({
        'passages': [
          {
            'id': 9999,
            'facts': [fact(quote: _hypotonic, term: 'burst')],
          },
        ],
      }),
    );
    expect(wrongDocument.skipped, 1);
    expect(await db.select(db.facts).get(), isEmpty);
  });

  test('several answers pasted together are all read', () {
    final objects = jsonObjectsIn('{"passages": []}\n\ntext {"passages": []}');
    expect(objects, hasLength(2));
  });
}
