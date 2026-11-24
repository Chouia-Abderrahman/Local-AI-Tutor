/// Writing study material with an outside AI (ChatGPT, Claude, ...): the app
/// exports a prompt holding the passages, the student pastes it into the
/// chat, and pastes the JSON answer back. The answer goes through the same
/// code checks as the on-phone model's: quotes must be on the page, cloze
/// cards are built by code, multiple choice must pass the distractor rules.
library;

import 'dart:convert';

import '../llm/json_text.dart';
import '../llm/llm_engine.dart';
import '../text/matching.dart';
import 'chunk_generator.dart';
import 'generation_repository.dart';
import 'json_model.dart';
import 'profile.dart';
import 'prompts.dart' show languageName;

/// The model name stored with questions that came from an outside AI.
const externalModelId = 'external-ai';

class ExportPart {
  const ExportPart({
    required this.number,
    required this.total,
    required this.passages,
    required this.prompt,
  });

  final int number;
  final int total;
  final int passages;
  final String prompt;
}

/// One prompt per [tokensPerPart] tokens of passages, so each fits in a chat.
List<ExportPart> exportParts(
  List<PassageInput> passages, {
  int tokensPerPart = 5000,
}) {
  final groups = <List<PassageInput>>[];
  var tokens = 0;
  for (final passage in passages) {
    if (groups.isEmpty || tokens + passage.tokens > tokensPerPart) {
      groups.add([]);
      tokens = 0;
    }
    groups.last.add(passage);
    tokens += passage.tokens;
  }
  return [
    for (final (i, group) in groups.indexed)
      ExportPart(
        number: i + 1,
        total: groups.length,
        passages: group.length,
        prompt: exportPrompt(group, part: i + 1, of: groups.length),
      ),
  ];
}

String exportPrompt(List<PassageInput> passages, {int part = 1, int of = 1}) {
  final language = languageName(
    passages.isEmpty ? null : passages.first.language,
  );
  final b = StringBuffer()
    ..writeln(
      'You write study material from passages of a textbook'
      '${of > 1 ? ' (part $part of $of)' : ''}. Use only what each passage '
      'says; never add facts from your own knowledge. Write in $language.',
    )
    ..writeln()
    ..writeln(
      'For EACH passage, list its most important facts (about one '
      'per 100 words, at least 2, at most 8). For each fact give:',
    )
    ..writeln(
      '- quote: copy, word for word, the ONE sentence of the passage '
      'that states the fact. It is checked against the passage, so do not '
      'change a single word.',
    )
    ..writeln('- statement: the fact in one short sentence of your own.')
    ..writeln(
      '- key_term: the key word or short phrase (1 to 4 words), '
      'copied exactly from the quote.',
    )
    ..writeln('- importance: 3 = essential, 2 = useful, 1 = detail.')
    ..writeln(
      '- front: a flashcard question about the fact. It must not '
      'contain the answer.',
    )
    ..writeln('- back: the short answer, in a few words.')
    ..writeln(
      '- multiple_choice: one multiple-choice question about the '
      'fact, with "question", "answer", "distractors" (exactly 3 wrong '
      'answers) and "explanation" (one sentence saying why the answer is '
      'right).',
    )
    ..writeln()
    ..writeln(
      'Multiple-choice rules: the correct answer follows from the '
      'passage and is short (a word or phrase of at most 12 words, not a '
      'copied sentence). The three wrong answers are plausible, the same '
      'kind of thing as the answer and about as long, but clearly wrong '
      'according to the passage; never use something the passage says is '
      'true. No "all of the above" or "none of the above". The question '
      'must not contain the answer.',
    )
    ..writeln()
    ..writeln(
      'Reply with ONLY one JSON object, in this shape, and nothing '
      'else:',
    )
    ..writeln(
      '{"passages": [{"id": 12, "facts": [{"quote": "...", '
      '"statement": "...", "key_term": "...", "importance": 2, '
      '"front": "...", "back": "...", "multiple_choice": {"question": "...", '
      '"answer": "...", "distractors": ["...", "...", "..."], '
      '"explanation": "..."}}]}]}',
    )
    ..writeln(
      'Use each passage\'s id exactly as given. Include every '
      'passage.',
    )
    ..writeln();
  for (final passage in passages) {
    b
      ..writeln('=== PASSAGE id=${passage.chunkId} ===')
      ..writeln('Section: ${passage.headingPath}')
      ..writeln(passage.text)
      ..writeln();
  }
  return b.toString().trimRight();
}

/// What an import did.
class ImportSummary {
  const ImportSummary({
    this.passages = 0,
    this.facts = 0,
    this.questions = 0,
    this.rejected = 0,
    this.skipped = 0,
    this.problem,
  });

  /// Passages that got material.
  final int passages;
  final int facts;

  /// Cloze cards, flashcards and multiple choice added.
  final int questions;

  /// Items the checks refused (a quote not on the page, a bad option...).
  final int rejected;

  /// Passages left alone: unknown, from another document, or already done.
  final int skipped;

  /// Why nothing could be read, in words for the student.
  final String? problem;
}

/// Answers a generator's calls from an outside AI's JSON.
class _ReplayModel implements JsonModel {
  _ReplayModel(this._answers);

  final Map<String, Map<String, Object?> Function(int call)> _answers;
  final Map<String, int> _calls = {};

  @override
  String get modelName => externalModelId;

  @override
  Future<Map<String, Object?>> json({
    required String stage,
    required List<LlmMessage> messages,
    required Map<String, Object?> schema,
    required int maxTokens,
    double temperature = 0.2,
  }) async {
    final answer = _answers[stage];
    if (answer == null) throw StateError('No imported answer for $stage');
    final call = _calls[stage] = (_calls[stage] ?? -1) + 1;
    return answer(call);
  }
}

/// The JSON objects in [text], in order: a chat may reply with code fences,
/// and the student may paste the answers to several parts at once.
List<Map<String, Object?>> jsonObjectsIn(String text) {
  final found = <Map<String, Object?>>[];
  var rest = text;
  while (true) {
    final object = extractJsonObjectText(rest);
    if (object == null) break;
    rest = rest.substring(rest.indexOf(object) + object.length);
    try {
      final decoded = jsonDecode(object);
      if (decoded is Map) found.add(Map<String, Object?>.from(decoded));
    } on FormatException {
      // Not JSON after all: look at what follows.
    }
  }
  return found;
}

/// Reads an outside AI's answer and stores it for [documentId], passage by
/// passage, through the generator's own checks.
Future<ImportSummary> importExternalAnswer({
  required GenerationRepository repo,
  required int documentId,
  required String text,
}) async {
  final objects = jsonObjectsIn(text);
  final entries = [
    for (final object in objects)
      for (final p in (object['passages'] as List? ?? const []))
        if (p is Map) Map<String, Object?>.from(p),
  ];
  if (entries.isEmpty) {
    return ImportSummary(
      problem: objects.isEmpty
          ? 'No JSON found. Paste the whole reply of the chat.'
          : 'The JSON has no "passages" list. Ask the chat to follow the '
                'shape in the prompt.',
    );
  }

  final profile = GenerationProfile.imported();
  var passagesDone = 0, factCount = 0, questionCount = 0;
  var rejected = 0, skipped = 0;

  for (final entry in entries) {
    final id = (entry['id'] as num?)?.toInt();
    final rawFacts = [
      for (final f in (entry['facts'] as List? ?? const []))
        if (f is Map) Map<String, Object?>.from(f),
    ];
    if (id == null || rawFacts.isEmpty) {
      skipped++;
      continue;
    }
    final chunk = await repo.chunkOrNull(id);
    if (chunk == null ||
        chunk.documentId != documentId ||
        await repo.hasFacts(id)) {
      skipped++;
      continue;
    }
    final (passage, _) = await repo.passage(id);

    // Facts: quotes verified, cloze cards built by code, flashcards checked.
    final factsResult = await ChunkGenerator(
      model: _ReplayModel({
        'facts': (_) => {'facts': rawFacts},
      }),
      profile: profile,
    ).facts(passage);
    await repo.saveFacts(
      chunk: chunk,
      result: factsResult,
      profile: profile,
      modelId: externalModelId,
    );
    rejected += factsResult.rejections.length;

    // Multiple choice: each saved fact takes the question written for the
    // fact with the same quote.
    final byQuote = <String, Map<String, Object?>>{};
    for (final raw in rawFacts) {
      final mc = raw['multiple_choice'];
      final match = findQuote(passage.text, '${raw['quote'] ?? ''}');
      if (mc is Map && match != null) {
        byQuote[match.text] = Map<String, Object?>.from(mc);
      }
    }
    final facts = await repo.factsNeedingQuestions(id, profile.quality);
    var kept = 0;
    if (facts.isNotEmpty && byQuote.isNotEmpty) {
      final questions =
          await ChunkGenerator(
            model: _ReplayModel({
              // The generator asks in batches of facts, numbering them from 1.
              'mcq': (call) => {
                'questions': [
                  for (final (i, fact)
                      in facts
                          .skip(call * ChunkGenerator.normalBatch)
                          .take(ChunkGenerator.normalBatch)
                          .indexed)
                    if (byQuote[fact.quote] case final mc?)
                      {'fact': i + 1, ...mc},
                ],
              },
            }),
            profile: profile,
          ).questions(
            passage,
            facts,
            existingQuestions: await repo.existingQuestionTexts(documentId),
          );
      await repo.saveQuestions(
        chunk: chunk,
        facts: facts,
        result: questions,
        profile: profile,
        modelId: externalModelId,
      );
      kept += questions.questions.length;
      rejected += questions.rejections.length;
    }
    passagesDone++;
    factCount += factsResult.facts.length;
    questionCount += factsResult.questions.length + kept;
  }

  return ImportSummary(
    passages: passagesDone,
    facts: factCount,
    questions: questionCount,
    rejected: rejected,
    skipped: skipped,
    problem: passagesDone == 0
        ? 'Nothing was added: the passages are unknown, from another '
              'document, or already have questions.'
        : null,
  );
}
