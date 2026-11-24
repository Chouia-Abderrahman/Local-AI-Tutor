import 'dart:math' as math;

import '../ingest/chunker.dart';
import '../text/matching.dart';
import 'checks.dart';
import 'cloze.dart';
import 'json_model.dart';
import 'profile.dart';
import 'prompts.dart';

enum QuestionType { cloze, flashcard, mcq }

/// What a "generate more" run adds to facts that already have questions.
enum MoreKind {
  mcq('Multiple choice', QuestionType.mcq),
  flashcard('Flashcards', QuestionType.flashcard),
  cloze('Fill in the blank', QuestionType.cloze);

  const MoreKind(this.label, this.type);

  final String label;
  final QuestionType type;
}

/// One passage (chunk) and what the prompts need to know about it.
class PassageInput {
  const PassageInput({
    required this.chunkId,
    required this.text,
    required this.headingPath,
    required this.language,
    this.context,
  });

  final int chunkId;
  final String text;
  final String headingPath;
  final String? language;

  /// Neighboring text of the same section, for Apply/Analyze questions.
  final String? context;

  int get tokens => estimateTokens(text);
}

class FactDraft {
  const FactDraft({
    required this.quote,
    required this.quoteStart,
    required this.quoteEnd,
    required this.statement,
    required this.keyTerm,
    required this.importance,
  });

  /// The source's own sentence (not the model's copy of it).
  final String quote;
  final int quoteStart;
  final int quoteEnd;
  final String statement;
  final String keyTerm;
  final int importance;
}

/// An existing fact the question stage writes questions for.
class FactInput {
  const FactInput({
    required this.id,
    required this.statement,
    required this.quote,
    this.existing = const [],
  });

  final int id;
  final String statement;
  final String quote;

  /// What the fact already has of the kind being added, so new ones differ:
  /// the questions' text, or for blanks the words already blanked.
  final List<String> existing;
}

class QuestionDraft {
  const QuestionDraft({
    required this.factIndex,
    required this.type,
    required this.depth,
    required this.prompt,
    required this.answer,
    this.distractors = const [],
    this.explanation,
    this.distractorNotes = const [],
    this.checks = const {},
  });

  /// Index into the facts it was written for.
  final int factIndex;
  final QuestionType type;
  final Depth depth;
  final String prompt;
  final String answer;
  final List<String> distractors;
  final String? explanation;
  final List<String> distractorNotes;

  /// What verification it passed, stored with the question.
  final Map<String, Object?> checks;

  QuestionDraft withFactIndex(int index) => QuestionDraft(
    factIndex: index,
    type: type,
    depth: depth,
    prompt: prompt,
    answer: answer,
    distractors: distractors,
    explanation: explanation,
    distractorNotes: distractorNotes,
    checks: checks,
  );
}

class RejectionDraft {
  const RejectionDraft(this.stage, this.reason, this.payload);

  final String stage;

  /// A [CheckFailure] name, or a short code for other reasons.
  final String reason;
  final Map<String, Object?> payload;
}

class FactsResult {
  const FactsResult(this.facts, this.questions, this.rejections);

  final List<FactDraft> facts;

  /// Cloze cards and flashcards; [QuestionDraft.factIndex] indexes [facts].
  final List<QuestionDraft> questions;
  final List<RejectionDraft> rejections;
}

class QuestionsResult {
  const QuestionsResult(this.questions, this.rejections);

  /// Multiple-choice questions; [QuestionDraft.factIndex] indexes the facts
  /// that were passed in.
  final List<QuestionDraft> questions;
  final List<RejectionDraft> rejections;
}

/// Turns one passage into verified study items, following a
/// [GenerationProfile]. Each stage is one batched model call per passage,
/// because Qwen3.5 can't reuse a cached prompt between calls.
class ChunkGenerator {
  ChunkGenerator({
    required this.model,
    required this.profile,
    this.small = false,
  });

  final JsonModel model;
  final GenerationProfile profile;

  /// A small model: asked for fewer items per call, and a question that
  /// fails every check gets one more try.
  final bool small;

  /// Facts per model call for a normal model.
  static const normalBatch = 6;

  int get _batch => small ? 2 : normalBatch;

  /// Facts asked for in one call.
  int get _factsPerCall => small ? 3 : 8;

  /// Model calls [facts] makes for [passage], for progress.
  int factsCalls(PassageInput passage) =>
      (factsWanted(passage.tokens) / _factsPerCall).ceil();

  /// Model calls [questions] makes for [facts] facts: writing them, the
  /// blind checks and the critique. A small model's retry is not counted.
  int questionCalls(int facts, {int keepPerFact = 1}) {
    if (facts == 0 || !profile.multipleChoice) return 0;
    final candidates = facts * math.max(profile.candidatesPerFact, keepPerFact);
    final checks =
        (candidates / _batch).ceil() *
        (profile.blindRuns + (profile.critique ? 1 : 0));
    return (facts / _batch).ceil() + checks;
  }

  /// Model calls [moreFlashcards] or [moreClozes] make for [facts] facts.
  int moreCalls(int facts) => (facts / _batch).ceil();

  /// Stage 1: facts with verified quotes, plus a cloze card (built by code)
  /// and a flashcard for each.
  Future<FactsResult> facts(PassageInput passage) async {
    final wanted = factsWanted(passage.tokens);
    final facts = <FactDraft>[];
    final questions = <QuestionDraft>[];
    final rejections = <RejectionDraft>[];

    // One call, or for a small model rounds of a few facts each, every round
    // told which facts are already listed.
    var asked = 0;
    while (asked < wanted) {
      final count = math.min(_factsPerCall, wanted - asked);
      final json = await model.json(
        stage: 'facts',
        messages: factsMessages(
          headingPath: passage.headingPath,
          text: passage.text,
          language: passage.language,
          count: count,
          alreadyListed: [for (final f in facts) f.statement],
        ),
        schema: factsSchema(count),
        maxTokens: 100 + count * 170,
        temperature: 0.2,
      );
      asked += count;
      _readFacts(json, passage, facts, questions, rejections);
    }
    return FactsResult(facts, questions, rejections);
  }

  /// Checks the facts one reply lists and adds the good ones, with the cloze
  /// card and flashcard of each.
  void _readFacts(
    Map<String, Object?> json,
    PassageInput passage,
    List<FactDraft> facts,
    List<QuestionDraft> questions,
    List<RejectionDraft> rejections,
  ) {
    for (final raw in _list(json['facts'])) {
      final item = _map(raw);
      String field(String key) => '${item[key] ?? ''}'.trim();

      final match = findQuote(passage.text, field('quote'));
      if (match == null) {
        rejections.add(
          RejectionDraft('facts', CheckFailure.quoteNotFound.name, item),
        );
        continue;
      }
      final statement = field('statement').isEmpty
          ? match.text
          : field('statement');
      final duplicate = facts.any(
        (f) =>
            _overlap(f.quoteStart, f.quoteEnd, match.start, match.end) > 0.5 ||
            similarity(f.statement, statement) >= 0.85,
      );
      if (duplicate) {
        rejections.add(
          RejectionDraft('facts', CheckFailure.duplicateFact.name, item),
        );
        continue;
      }

      final fact = FactDraft(
        quote: match.text,
        quoteStart: match.start,
        quoteEnd: match.end,
        statement: statement,
        keyTerm: stripQuoteWrapping(field('key_term')),
        importance: ((item['importance'] as num?)?.toInt() ?? 2).clamp(1, 3),
      );
      facts.add(fact);
      final index = facts.length - 1;

      final cloze = profile.clozes
          ? buildCloze(fact.quote, fact.keyTerm)
          : null;
      if (!profile.clozes) {
        // Not asked for.
      } else if (cloze != null) {
        questions.add(
          QuestionDraft(
            factIndex: index,
            type: QuestionType.cloze,
            depth: Depth.recall,
            prompt: cloze.prompt,
            answer: cloze.answer,
          ),
        );
      } else {
        rejections.add(
          RejectionDraft('cloze', 'keyTermUnusable', {
            'quote': fact.quote,
            'key_term': fact.keyTerm,
          }),
        );
      }

      if (!profile.flashcards) continue;
      final failures = checkFlashcard(
        front: field('front'),
        back: field('back'),
        quote: fact.quote,
        statement: statement,
      );
      if (failures.isEmpty) {
        questions.add(
          QuestionDraft(
            factIndex: index,
            type: QuestionType.flashcard,
            depth: Depth.recall,
            prompt: field('front'),
            answer: field('back'),
          ),
        );
      } else {
        rejections.add(
          RejectionDraft('flashcard', failures.first.name, {
            'front': field('front'),
            'back': field('back'),
          }),
        );
      }
    }
  }

  /// Stage 2: multiple-choice questions for [facts], then the blind check
  /// and (Thorough and up) the critique, keeping the best question per fact.
  ///
  /// [keepPerFact] above 1 keeps that many questions per fact (for "generate
  /// more"); [variation] changes the sampling so a repeated request doesn't
  /// replay a cached reply.
  Future<QuestionsResult> questions(
    PassageInput passage,
    List<FactInput> facts, {
    Iterable<String> existingQuestions = const [],
    int keepPerFact = 1,
    int variation = 0,
    bool retried = false,
  }) async {
    if (facts.isEmpty || !profile.multipleChoice) {
      return const QuestionsResult([], []);
    }
    final rejections = <RejectionDraft>[];
    final depths = profile.usableDepths;
    final candidatesPer = math.max(profile.candidatesPerFact, keepPerFact);
    final briefs = [
      for (final (i, fact) in facts.indexed)
        FactBrief(
          statement: fact.statement,
          quote: fact.quote,
          depth: depths[i % depths.length],
          alreadyAsked: fact.existing,
        ),
    ];

    // Write candidates in batches of facts so each reply stays short.
    final candidates = <_Candidate>[];
    for (final start in _starts(facts.length, _batch)) {
      final batch = briefs.sublist(
        start,
        math.min(start + _batch, briefs.length),
      );
      final notes = profile.explanation == ExplanationLevel.withDistractors;
      final json = await model.json(
        stage: 'mcq',
        messages: mcqMessages(
          headingPath: passage.headingPath,
          text: passage.text,
          language: passage.language,
          facts: batch,
          perFact: candidatesPer,
          explanation: profile.explanation,
          context: profile.neighborContext ? passage.context : null,
        ),
        schema: mcqSchema(
          maxQuestions: batch.length * candidatesPer,
          distractorNotes: notes,
        ),
        maxTokens: 120 + batch.length * candidatesPer * (notes ? 240 : 180),
        temperature: _temperature(0.5, variation),
      );
      for (final raw in _list(json['questions'])) {
        final item = _map(raw);
        final number = (item['fact'] as num?)?.toInt() ?? 0;
        if (number < 1 || number > batch.length) {
          rejections.add(RejectionDraft('mcq', 'unknownFact', item));
          continue;
        }
        final index = start + number - 1;
        final candidate = _Candidate(
          factIndex: index,
          depth: briefs[index].depth,
          question: '${item['question'] ?? ''}'.trim(),
          answer: '${item['answer'] ?? ''}'.trim(),
          distractors: [
            for (final d in _list(item['distractors'])) '$d'.trim(),
          ],
          explanation: '${item['explanation'] ?? ''}'.trim(),
          notes: [for (final n in _list(item['why_wrong'])) '$n'.trim()],
        );
        if (_admit(candidate, passage, facts, existingQuestions, rejections)) {
          candidates.add(candidate);
        }
      }
    }

    for (var run = 0; run < profile.blindRuns; run++) {
      await _blindCheck(passage, candidates, run);
    }

    final accepted = <_Candidate>[];
    if (profile.critique && candidates.isNotEmpty) {
      accepted.addAll(
        await _critique(
          passage,
          facts,
          candidates,
          existingQuestions,
          rejections,
        ),
      );
    } else {
      for (final candidate in candidates) {
        if (candidate.problems.isEmpty) {
          accepted.add(candidate);
        } else {
          rejections.add(candidate.rejection(candidate.problems.first.name));
        }
      }
    }

    // Keep the best candidates per fact, and drop near-duplicates across
    // facts.
    final byFact = <int, List<_Candidate>>{};
    for (final c in accepted) {
      byFact.putIfAbsent(c.factIndex, () => []).add(c);
    }
    final kept = <QuestionDraft>[];
    final keptTexts = <String>[];
    for (final entry in byFact.entries) {
      final ranked = entry.value..sort((a, b) => b.score.compareTo(a.score));
      var taken = 0;
      for (final candidate in ranked) {
        if (taken >= keepPerFact) break;
        final text = '${candidate.question} ${candidate.answer}';
        if (keptTexts.any((other) => similarity(text, other) >= 0.8)) {
          rejections.add(
            candidate.rejection(CheckFailure.duplicateQuestion.name),
          );
          continue;
        }
        keptTexts.add(text);
        kept.add(candidate.toDraft(profile));
        taken++;
      }
    }

    // A small model gets one more try, at another temperature, for the facts
    // whose questions all failed.
    if (small && !retried) {
      final done = {for (final q in kept) q.factIndex};
      final missing = [
        for (final i in List.generate(facts.length, (i) => i))
          if (!done.contains(i)) i,
      ];
      if (missing.isNotEmpty) {
        final again = await questions(
          passage,
          [for (final i in missing) facts[i]],
          existingQuestions: [
            ...existingQuestions,
            for (final q in kept) q.prompt,
          ],
          keepPerFact: keepPerFact,
          variation: variation + 1,
          retried: true,
        );
        kept.addAll([
          for (final q in again.questions)
            q.withFactIndex(missing[q.factIndex]),
        ]);
        rejections.addAll(again.rejections);
      }
    }
    return QuestionsResult(kept, rejections);
  }

  /// Extra flashcards for facts that have some: [perFact] each, worded
  /// differently from the ones they have. No blind check: a flashcard has no
  /// options to mis-key, and the answer must come from the source.
  Future<QuestionsResult> moreFlashcards(
    PassageInput passage,
    List<FactInput> facts, {
    int perFact = 1,
    int variation = 0,
  }) async {
    final rejections = <RejectionDraft>[];
    final drafts = <QuestionDraft>[];
    final perFactTaken = <int, List<String>>{};
    for (final start in _starts(facts.length, _batch)) {
      final batch = facts.sublist(
        start,
        math.min(start + _batch, facts.length),
      );
      final json = await model.json(
        stage: 'flashcards',
        messages: flashcardsMessages(
          headingPath: passage.headingPath,
          text: passage.text,
          language: passage.language,
          facts: [
            for (final f in batch)
              CardFactBrief(
                statement: f.statement,
                quote: f.quote,
                alreadyHave: f.existing,
              ),
          ],
          perFact: perFact,
        ),
        schema: flashcardsSchema(batch.length * perFact),
        maxTokens: 80 + batch.length * perFact * 90,
        temperature: _temperature(0.5, variation),
      );
      for (final raw in _list(json['cards'])) {
        final item = _map(raw);
        final number = (item['fact'] as num?)?.toInt() ?? 0;
        if (number < 1 || number > batch.length) {
          rejections.add(RejectionDraft('flashcard', 'unknownFact', item));
          continue;
        }
        final index = start + number - 1;
        final fact = facts[index];
        final front = '${item['front'] ?? ''}'.trim();
        final back = '${item['back'] ?? ''}'.trim();
        final failures = checkFlashcard(
          front: front,
          back: back,
          quote: fact.quote,
          statement: fact.statement,
        );
        final taken = perFactTaken.putIfAbsent(index, () => []);
        final payload = {'front': front, 'back': back};
        if (failures.isNotEmpty) {
          rejections.add(
            RejectionDraft('flashcard', failures.first.name, payload),
          );
        } else if (taken.length >= perFact) {
          continue;
        } else if ([
          ...fact.existing,
          ...taken,
        ].any((other) => similarity(front, other) >= 0.8)) {
          rejections.add(
            RejectionDraft(
              'flashcard',
              CheckFailure.duplicateQuestion.name,
              payload,
            ),
          );
        } else {
          taken.add(front);
          drafts.add(
            QuestionDraft(
              factIndex: index,
              type: QuestionType.flashcard,
              depth: Depth.recall,
              prompt: front,
              answer: back,
            ),
          );
        }
      }
    }
    return QuestionsResult(drafts, rejections);
  }

  /// Extra fill-in-the-blank cards: the model names other key terms of each
  /// fact's sentence and code blanks them, so the sentence stays verbatim.
  Future<QuestionsResult> moreClozes(
    PassageInput passage,
    List<FactInput> facts, {
    int perFact = 1,
    int variation = 0,
  }) async {
    final rejections = <RejectionDraft>[];
    final drafts = <QuestionDraft>[];
    final blanked = <int, List<String>>{};
    for (final start in _starts(facts.length, _batch)) {
      final batch = facts.sublist(
        start,
        math.min(start + _batch, facts.length),
      );
      final json = await model.json(
        stage: 'blanks',
        messages: blanksMessages(
          headingPath: passage.headingPath,
          text: passage.text,
          language: passage.language,
          facts: [
            for (final f in batch)
              CardFactBrief(
                statement: f.statement,
                quote: f.quote,
                alreadyHave: f.existing,
              ),
          ],
          perFact: perFact,
        ),
        schema: blanksSchema(batch.length * perFact),
        maxTokens: 60 + batch.length * perFact * 30,
        temperature: _temperature(0.4, variation),
      );
      for (final raw in _list(json['terms'])) {
        final item = _map(raw);
        final number = (item['fact'] as num?)?.toInt() ?? 0;
        if (number < 1 || number > batch.length) {
          rejections.add(RejectionDraft('cloze', 'unknownFact', item));
          continue;
        }
        final index = start + number - 1;
        final fact = facts[index];
        final cloze = buildCloze(fact.quote, '${item['term'] ?? ''}');
        final taken = blanked.putIfAbsent(
          index,
          () => [for (final e in fact.existing) normalizeForMatch(e)],
        );
        if (cloze == null) {
          rejections.add(RejectionDraft('cloze', 'keyTermUnusable', item));
        } else if (taken.length - fact.existing.length >= perFact) {
          continue;
        } else if (taken.contains(normalizeForMatch(cloze.answer))) {
          rejections.add(
            RejectionDraft('cloze', CheckFailure.duplicateQuestion.name, {
              'term': cloze.answer,
            }),
          );
        } else {
          taken.add(normalizeForMatch(cloze.answer));
          drafts.add(
            QuestionDraft(
              factIndex: index,
              type: QuestionType.cloze,
              depth: Depth.recall,
              prompt: cloze.prompt,
              answer: cloze.answer,
            ),
          );
        }
      }
    }
    return QuestionsResult(drafts, rejections);
  }

  /// Sampling temperature that shifts a little with [variation], so asking
  /// again isn't answered from the cache. Zero leaves it as [base].
  static double _temperature(double base, int variation) =>
      base + (variation % 5) * 0.03;

  /// Runs the code checks; true when the candidate may continue.
  bool _admit(
    _Candidate c,
    PassageInput passage,
    List<FactInput> facts,
    Iterable<String> existingQuestions,
    List<RejectionDraft> rejections,
  ) {
    final fact = facts[c.factIndex];
    final failures = checkMcq(
      question: c.question,
      answer: c.answer,
      distractors: c.distractors,
      quote: fact.quote,
      statement: fact.statement,
      passage: passage.text,
      language: passage.language,
      requireGrounding: c.depth == Depth.recall || c.depth == Depth.understand,
      otherQuestions: existingQuestions,
    );
    final hard = failures.where((f) => !f.soft || !profile.critique).toList();
    if (hard.isNotEmpty) {
      rejections.add(c.rejection(hard.first.name));
      return false;
    }
    c.problems.addAll(failures);
    return true;
  }

  Future<void> _blindCheck(
    PassageInput passage,
    List<_Candidate> candidates,
    int run,
  ) async {
    for (final start in _starts(candidates.length, _batch)) {
      final batch = candidates.sublist(
        start,
        math.min(start + _batch, candidates.length),
      );
      final shuffled = [for (final c in batch) c.shuffled(run)];
      final json = await model.json(
        stage: 'blind',
        messages: blindMessages(
          headingPath: passage.headingPath,
          text: passage.text,
          language: passage.language,
          items: [
            for (final (i, c) in batch.indexed)
              BlindItem(question: c.question, options: shuffled[i].$1),
          ],
        ),
        schema: blindSchema(batch.length),
        maxTokens: 40 + batch.length * 30,
        temperature: 0,
      );
      final choices = <int, String>{
        for (final raw in _list(json['answers']))
          ((_map(raw)['question'] as num?)?.toInt() ?? 0):
              '${_map(raw)['choice']}',
      };
      for (final (i, c) in batch.indexed) {
        final (options, correct) = shuffled[i];
        final choice = optionLetters.indexOf(choices[i + 1] ?? '');
        if (choice == correct) {
          c.blindPasses++;
        } else {
          c.problems.add(CheckFailure.blindMismatch);
          c.blindChoice = choice >= 0 ? options[choice] : null;
        }
      }
    }
  }

  Future<List<_Candidate>> _critique(
    PassageInput passage,
    List<FactInput> facts,
    List<_Candidate> candidates,
    Iterable<String> existingQuestions,
    List<RejectionDraft> rejections,
  ) async {
    final accepted = <_Candidate>[];
    final rewritten = <_Candidate>[];
    for (final start in _starts(candidates.length, _batch)) {
      final batch = candidates.sublist(
        start,
        math.min(start + _batch, candidates.length),
      );
      final json = await model.json(
        stage: 'critique',
        messages: critiqueMessages(
          headingPath: passage.headingPath,
          text: passage.text,
          language: passage.language,
          items: [for (final c in batch) c.critiqueItem()],
        ),
        schema: critiqueSchema(batch.length),
        maxTokens: 60 + batch.length * 200,
        temperature: 0.2,
      );
      final reviews = <int, Map<String, Object?>>{
        for (final raw in _list(json['reviews']))
          ((_map(raw)['question'] as num?)?.toInt() ?? 0): _map(raw),
      };
      for (final (i, c) in batch.indexed) {
        final review = reviews[i + 1];
        final ok = review?['ok'] == true;
        if (ok && c.problems.isEmpty) {
          c.critique = 'ok';
          accepted.add(c);
          continue;
        }
        final fixed = review == null ? null : c.fixedFrom(review);
        if (fixed == null) {
          rejections.add(
            c.rejection(
              c.problems.isNotEmpty
                  ? c.problems.first.name
                  : CheckFailure.critiqueRejected.name,
            ),
          );
          continue;
        }
        final fact = facts[fixed.factIndex];
        final failures = checkMcq(
          question: fixed.question,
          answer: fixed.answer,
          distractors: fixed.distractors,
          quote: fact.quote,
          statement: fact.statement,
          passage: passage.text,
          language: passage.language,
          requireGrounding:
              fixed.depth == Depth.recall || fixed.depth == Depth.understand,
          otherQuestions: existingQuestions,
        );
        if (failures.isNotEmpty) {
          rejections.add(fixed.rejection(failures.first.name));
        } else {
          rewritten.add(fixed);
        }
      }
    }
    // A rewrite must pass the blind check again.
    if (rewritten.isNotEmpty && profile.blindRuns > 0) {
      await _blindCheck(passage, rewritten, 7);
    }
    for (final c in rewritten) {
      if (c.problems.isEmpty) {
        accepted.add(c);
      } else {
        rejections.add(c.rejection(c.problems.first.name));
      }
    }
    return accepted;
  }

  static Iterable<int> _starts(int length, int size) sync* {
    for (var i = 0; i < length; i += size) {
      yield i;
    }
  }

  static double _overlap(int aStart, int aEnd, int bStart, int bEnd) {
    final overlap = math.min(aEnd, bEnd) - math.max(aStart, bStart);
    if (overlap <= 0) return 0;
    return overlap / math.min(aEnd - aStart, bEnd - bStart);
  }

  static List<Object?> _list(Object? value) => value is List ? value : const [];

  static Map<String, Object?> _map(Object? value) =>
      value is Map ? Map<String, Object?>.from(value) : const {};
}

class _Candidate {
  _Candidate({
    required this.factIndex,
    required this.depth,
    required this.question,
    required this.answer,
    required this.distractors,
    required this.explanation,
    required this.notes,
    this.rewritten = false,
  });

  final int factIndex;
  final Depth depth;
  final String question;
  final String answer;
  final List<String> distractors;
  final String explanation;
  final List<String> notes;
  final bool rewritten;

  final List<CheckFailure> problems = [];
  int blindPasses = 0;
  String? blindChoice;
  String? critique;

  /// Options in a shuffled order that is stable per question and run, and
  /// the index of the correct one.
  (List<String>, int) shuffled(int run) {
    final options = [answer, ...distractors];
    final random = math.Random(_fnv1a('$question|$run'));
    final order = List<int>.generate(options.length, (i) => i)..shuffle(random);
    return ([for (final i in order) options[i]], order.indexOf(0));
  }

  CritiqueItem critiqueItem() => CritiqueItem(
    question: question,
    answer: answer,
    distractors: distractors,
    knownProblem: problems.isEmpty
        ? null
        : [
            for (final p in problems)
              p == CheckFailure.blindMismatch && blindChoice != null
                  ? 'A careful reader chose "$blindChoice" instead.'
                  : p.description,
          ].join(' '),
  );

  _Candidate? fixedFrom(Map<String, Object?> review) {
    final q = '${review['fixed_question'] ?? ''}'.trim();
    final a = '${review['fixed_answer'] ?? ''}'.trim();
    final d = [
      for (final x in (review['fixed_distractors'] as List? ?? const []))
        '$x'.trim(),
    ];
    if (q.isEmpty || a.isEmpty || d.length != 3) return null;
    return _Candidate(
      factIndex: factIndex,
      depth: depth,
      question: q,
      answer: a,
      distractors: d,
      explanation: '${review['fixed_explanation'] ?? explanation}'.trim(),
      notes: const [],
      rewritten: true,
    )..critique = 'rewritten';
  }

  double get score {
    final mean = distractors.isEmpty
        ? 1.0
        : distractors.fold<int>(0, (n, d) => n + d.length) / distractors.length;
    final balance = (answer.length - mean).abs() / math.max(mean, 1);
    return blindPasses * 2 -
        problems.length * 3 -
        (rewritten ? 0.5 : 0) -
        balance;
  }

  RejectionDraft rejection(String reason) => RejectionDraft('mcq', reason, {
    'question': question,
    'answer': answer,
    'distractors': distractors,
    if (blindChoice != null) 'blind_choice': blindChoice,
    if (rewritten) 'rewritten': true,
  });

  QuestionDraft toDraft(GenerationProfile profile) => QuestionDraft(
    factIndex: factIndex,
    type: QuestionType.mcq,
    depth: depth,
    prompt: question,
    answer: answer,
    distractors: distractors,
    explanation: explanation.isEmpty ? null : explanation,
    distractorNotes: notes.length == 3 ? notes : const [],
    checks: {
      'blind': blindPasses,
      'critique': ?critique,
      'candidates': profile.candidatesPerFact,
    },
  );

  static int _fnv1a(String text) {
    var hash = 0x811C9DC5;
    for (final unit in text.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash;
  }
}
