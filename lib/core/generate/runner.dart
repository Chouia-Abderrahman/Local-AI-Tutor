import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../llm/llm_engine.dart';
import 'chunk_generator.dart';
import 'generation_repository.dart';
import 'json_model.dart';
import '../llm/model_catalog.dart';
import 'profile.dart';

@immutable
class RunnerState {
  const RunnerState({
    this.working = false,
    this.paused = false,
    this.message,
    this.jobId,
    this.stage,
    this.heading,
    this.done = 0,
    this.total = 0,
    this.secondsLeft,
  });

  final bool working;
  final bool paused;

  /// Why work isn't progressing, such as no model being loaded.
  final String? message;
  final int? jobId;
  final String? stage;
  final String? heading;
  final int done;
  final int total;

  /// Estimated time left for the current job, once known.
  final int? secondsLeft;
}

/// What the runner is doing inside the passage it works on, updated as the
/// model writes. Kept apart from [RunnerState] because screens reload from
/// the database on every runner state, and this changes several times a
/// second.
@immutable
class ItemActivity {
  const ItemActivity({
    required this.jobId,
    required this.step,
    required this.since,
    this.heading,
    this.call = 0,
    this.calls = 0,
    this.tokens = 0,
    this.fraction = 0,
  });

  final int jobId;

  /// [loading] while the model is made ready, then the model stage that
  /// runs: `facts`, `mcq`, `blind`, `critique`, `flashcards` or `blanks`.
  final String step;

  /// When [step] began, or the current model call.
  final DateTime since;
  final String? heading;

  /// The model call in progress, counted from 1, and how many the passage
  /// needs (0 until known).
  final int call;
  final int calls;

  /// Tokens written in this call; 0 while the model reads its prompt.
  final int tokens;

  /// Share of the passage done, from 0 to 0.95. It never goes back.
  final double fraction;

  static const loading = 'loading';

  bool get reading => step != loading && tokens == 0;
}

/// Works through queued job items one at a time, in the background of the
/// app. Every item is saved as it finishes, so a killed app resumes where it
/// stopped; model outputs are cached, so a retried item doesn't repeat calls.
class GenerationRunner {
  GenerationRunner({
    required this.repo,
    required this.prepareModel,
    Stream<int>? modelTokens,
    this.activityInterval = const Duration(milliseconds: 200),
  }) {
    _tokenSubscription = modelTokens?.listen(_onTokens);
  }

  final GenerationRepository repo;

  /// Token updates closer together than this are merged.
  final Duration activityInterval;

  /// Loads the model of [documentId] if needed (each document can have its
  /// own); null when no model is available.
  final Future<JsonModel?> Function(int documentId) prepareModel;

  final _states = StreamController<RunnerState>.broadcast();
  RunnerState _state = const RunnerState();
  bool _paused = false;
  String? _pauseReason;
  Future<void>? _loop;

  /// Set when [kick] is called while a loop runs; the loop may already be
  /// on its way out, so it starts again once it ends.
  bool _kickAgain = false;

  final _activities = StreamController<ItemActivity?>.broadcast();
  ItemActivity? _activity;
  StreamSubscription<int>? _tokenSubscription;
  final _sinceEmit = Stopwatch();

  // The model call in progress inside the current item.
  int _callsDone = 0;
  int _callsPlanned = 0;
  int _callMaxTokens = 0;
  int _callTokens = 0;

  /// A reply is usually about this share of the tokens a call allows.
  static const _typicalReplyShare = 0.6;

  /// Seconds per finished item, per stage, for time estimates.
  final Map<String, List<double>> _durations = {};

  static const maxAttempts = 2;

  Stream<RunnerState> get states => _states.stream;
  RunnerState get state => _state;

  /// Progress inside the current item; null between items.
  Stream<ItemActivity?> get activities => _activities.stream;
  ItemActivity? get activity => _activity;

  /// Whether the work loop runs, including while it loads a model before
  /// its first item (when [RunnerState.working] is still false).
  bool get isActive => _loop != null;

  /// Queues generation and starts working on it.
  ///
  /// With [more], adds [perFact] questions of that kind to facts that
  /// already have some, instead of generating from scratch.
  Future<int?> start({
    required int documentId,
    required GenerationProfile profile,
    List<int>? sectionIds,
    MoreKind? more,
    int perFact = 1,
  }) async {
    final jobId = await repo.createJob(
      documentId: documentId,
      profile: profile,
      sectionIds: sectionIds,
      more: more,
      perFact: perFact,
    );
    if (jobId != null) {
      _paused = false;
      _pauseReason = null;
      kick();
    }
    return jobId;
  }

  /// Resumes work left by an earlier run of the app.
  Future<void> resumePending() async {
    await repo.resetInterrupted();
    if (await repo.hasQueuedWork()) kick();
  }

  /// Pauses after the current model call. [reason] is shown to the user
  /// (for example, low battery).
  void pause({String? reason}) {
    _paused = true;
    _pauseReason = reason;
    _emit(
      RunnerState(
        paused: true,
        message: reason,
        jobId: _state.jobId,
        stage: _state.stage,
        heading: _state.heading,
        done: _state.done,
        total: _state.total,
      ),
    );
  }

  void resume() {
    _paused = false;
    _pauseReason = null;
    if (_loop != null) {
      // Still inside an item (a model call can't be interrupted): it goes
      // on, so show the work again instead of the pause.
      _emit(
        RunnerState(
          working: true,
          jobId: _state.jobId,
          stage: _state.stage,
          heading: _state.heading,
          done: _state.done,
          total: _state.total,
          secondsLeft: _state.secondsLeft,
        ),
      );
    }
    kick();
  }

  Future<void> cancelJob(int jobId) async {
    await repo.setJobStatus(jobId, 'cancelled');
  }

  /// Starts the work loop unless it is already running.
  void kick() {
    if (_loop != null) {
      _kickAgain = true;
      return;
    }
    _loop = _run().whenComplete(() {
      _loop = null;
      _emitActivity(null);
      if (_kickAgain) {
        _kickAgain = false;
        if (!_paused) kick();
      }
    });
  }

  /// Completes when no loop is running (for tests).
  Future<void> idle() async {
    while (_loop != null) {
      await _loop;
    }
  }

  Future<void> _run() async {
    if (_paused) return;
    while (!_paused) {
      final item = await repo.nextItem();
      if (item == null) break;
      _startItem(item.jobId);
      // Per item: documents can use different models, so the model in
      // memory may change between items.
      final model = await prepareModel(item.documentId);
      if (model == null) {
        _emit(
          const RunnerState(message: 'Load an AI model to generate questions.'),
        );
        return;
      }
      if (_paused) break;
      await repo.setItemStatus(item.itemId, 'running');
      final summary = await repo.summary(item.jobId);
      _emit(
        RunnerState(
          working: true,
          jobId: item.jobId,
          stage: item.stage,
          done: summary?.done ?? 0,
          total: summary?.total ?? 0,
          secondsLeft: _secondsLeft(summary),
        ),
      );
      final watch = Stopwatch()..start();
      try {
        final (:heading, :usedModel) = await _process(item, model);
        // Items with nothing left to do take no time; they would make the
        // estimate far too low.
        if (usedModel) {
          _durations
              .putIfAbsent(item.stage, () => [])
              .add(watch.elapsedMilliseconds / 1000);
        }
        await repo.setItemStatus(item.itemId, 'done');
        _emitActivity(null);
        _emit(_copy(heading: heading, done: _state.done + 1));
      } on LlmCancelledException {
        await repo.setItemStatus(item.itemId, 'queued');
        break;
      } on LlmNotLoadedException {
        await repo.setItemStatus(item.itemId, 'queued');
        _emit(
          const RunnerState(message: 'Load an AI model to generate questions.'),
        );
        return;
      } catch (error, stack) {
        debugPrint(
          'Generation failed for chunk ${item.chunkId}: $error\n$stack',
        );
        if (_paused) {
          // A call that dies while the runner is being paused (the app left
          // the screen and the system took the GPU away, say) did not fail
          // on its own account: try the item again later, without a strike.
          await repo.setItemStatus(item.itemId, 'queued');
          break;
        }
        final last = item.attempts + 1 >= maxAttempts;
        await repo.setItemStatus(
          item.itemId,
          last ? 'failed' : 'queued',
          error: '$error',
          countAttempt: true,
        );
      }
      _emitActivity(null);
      await repo.finishCompletedJobs();
    }
    _emitActivity(null);
    await repo.finishCompletedJobs();
    _emit(RunnerState(paused: _paused, message: _paused ? _pauseReason : null));
  }

  /// Runs one item. Returns the heading it worked on, for the status line,
  /// and whether it called the model.
  Future<({String heading, bool usedModel})> _process(
    WorkItem item,
    JsonModel model,
  ) async {
    // Small models write quickly but are less reliable: smaller jobs, more
    // checking.
    final small = isSmallModelFile(model.modelName);
    final profile = small ? item.profile.forSmallModel() : item.profile;
    final generator = ChunkGenerator(
      model: _TrackedModel(
        model,
        paused: () => _paused,
        onCall: _callStarted,
        onDone: _callEnded,
      ),
      profile: profile,
      small: small,
    );
    final needsContext =
        profile.neighborContext &&
        profile.usableDepths.any((d) => d == Depth.apply || d == Depth.analyze);
    final (passage, chunk) = await repo.passage(
      item.chunkId,
      withContext: needsContext,
    );
    _plan(heading: chunk.headingPath);

    var usedModel = false;
    if (item.stage == Stage.facts) {
      // Facts are shared by all qualities: extract them once per chunk.
      if (!await repo.hasFacts(chunk.id)) {
        usedModel = true;
        _plan(calls: generator.factsCalls(passage));
        final result = await generator.facts(passage);
        await repo.saveFacts(
          chunk: chunk,
          result: result,
          profile: profile,
          modelId: model.modelName,
        );
      }
    } else if (Stage.moreKind(item.stage) case final kind?) {
      final facts = await repo.factsForMore(chunk.id, kind);
      if (facts.isNotEmpty) {
        usedModel = true;
        _plan(
          calls: kind == MoreKind.mcq
              ? generator.questionCalls(facts.length, keepPerFact: item.perFact)
              : generator.moreCalls(facts.length),
        );
        final QuestionsResult result;
        switch (kind) {
          case MoreKind.mcq:
            result = await generator.questions(
              passage,
              facts,
              existingQuestions: await repo.existingQuestionTexts(
                chunk.documentId,
              ),
              keepPerFact: item.perFact,
              variation: item.jobId,
            );
          case MoreKind.flashcard:
            result = await generator.moreFlashcards(
              passage,
              facts,
              perFact: item.perFact,
              variation: item.jobId,
            );
          case MoreKind.cloze:
            result = await generator.moreClozes(
              passage,
              facts,
              perFact: item.perFact,
              variation: item.jobId,
            );
        }
        await repo.saveQuestions(
          chunk: chunk,
          facts: facts,
          result: result,
          profile: profile,
          modelId: model.modelName,
          replace: false,
        );
      }
    } else {
      final facts = await repo.factsNeedingQuestions(chunk.id, profile.quality);
      if (facts.isNotEmpty) {
        usedModel = true;
        _plan(calls: generator.questionCalls(facts.length));
        final result = await generator.questions(
          passage,
          facts,
          existingQuestions: await repo.existingQuestionTexts(chunk.documentId),
        );
        await repo.saveQuestions(
          chunk: chunk,
          facts: facts,
          result: result,
          profile: profile,
          modelId: model.modelName,
        );
      }
    }
    return (heading: chunk.headingPath, usedModel: usedModel);
  }

  int? _secondsLeft(JobSummary? summary) {
    if (summary == null) return null;
    double? average(String stage) {
      final samples = _durations[stage];
      if (samples == null || samples.isEmpty) return null;
      final recent = samples.length > 5
          ? samples.sublist(samples.length - 5)
          : samples;
      return recent.reduce((a, b) => a + b) / recent.length;
    }

    // Until a stage has run once, guess it from the facts stage: writing and
    // blind-checking questions took about 1.6 times as long in the M2 eval.
    final facts = average(Stage.facts);
    var seconds = 0.0;
    for (final entry in summary.remainingByStage.entries) {
      final perItem =
          average(entry.key) ??
          (facts == null
              ? null
              : entry.key == Stage.questions ||
                    entry.key == Stage.more(MoreKind.mcq)
              ? facts * 1.6
              : facts);
      if (perItem == null) return null;
      seconds += entry.value * perItem;
    }
    return seconds.round();
  }

  // ------------------------------------------------- progress in an item

  void _startItem(int jobId) {
    _callsDone = 0;
    _callsPlanned = 0;
    _callMaxTokens = 0;
    _callTokens = 0;
    _emitActivity(
      ItemActivity(
        jobId: jobId,
        step: ItemActivity.loading,
        since: DateTime.now(),
      ),
    );
  }

  /// Sets the passage's heading, or how many model calls it will take.
  void _plan({String? heading, int? calls}) {
    final current = _activity;
    if (current == null) return;
    if (calls != null) _callsPlanned = calls;
    _emitActivity(
      ItemActivity(
        jobId: current.jobId,
        step: current.step,
        since: current.since,
        heading: heading ?? current.heading,
        call: current.call,
        calls: _callsPlanned,
        tokens: current.tokens,
        fraction: current.fraction,
      ),
    );
  }

  void _callStarted(String stage, int maxTokens) {
    _callMaxTokens = maxTokens;
    _callTokens = 0;
    _updateActivity(step: stage, since: DateTime.now());
  }

  void _callEnded() {
    _callsDone++;
    _callMaxTokens = 0;
    _callTokens = 0;
    _updateActivity();
  }

  void _onTokens(int tokens) {
    if (_activity == null || _callMaxTokens == 0) return;
    _callTokens = tokens;
    if (_sinceEmit.isRunning && _sinceEmit.elapsed < activityInterval) return;
    _updateActivity();
  }

  void _updateActivity({String? step, DateTime? since}) {
    final current = _activity;
    if (current == null) return;
    final inCall = _callMaxTokens > 0;
    final planned = math.max(_callsPlanned, _callsDone + (inCall ? 1 : 0));
    final callShare = inCall
        ? (_callTokens / (_callMaxTokens * _typicalReplyShare)).clamp(0.0, 0.95)
        : 0.0;
    final fraction = planned == 0
        ? 0.0
        : ((_callsDone + callShare) / planned).clamp(0.0, 0.95);
    _emitActivity(
      ItemActivity(
        jobId: current.jobId,
        step: step ?? current.step,
        since: since ?? current.since,
        heading: current.heading,
        call: _callsDone + (inCall ? 1 : 0),
        calls: _callsPlanned,
        tokens: _callTokens,
        fraction: math.max(fraction, current.fraction),
      ),
    );
  }

  void _emitActivity(ItemActivity? activity) {
    if (activity == null && _activity == null) return;
    _activity = activity;
    _sinceEmit
      ..reset()
      ..start();
    if (!_activities.isClosed) _activities.add(activity);
  }

  RunnerState _copy({bool? paused, String? heading, int? done}) => RunnerState(
    working: _state.working && !(paused ?? false),
    paused: paused ?? _state.paused,
    message: _state.message,
    jobId: _state.jobId,
    stage: _state.stage,
    heading: heading ?? _state.heading,
    done: done ?? _state.done,
    total: _state.total,
    secondsLeft: _state.secondsLeft,
  );

  void _emit(RunnerState state) {
    _state = state;
    if (!_states.isClosed) _states.add(state);
  }

  Future<void> dispose() async {
    _paused = true;
    await _tokenSubscription?.cancel();
    await _states.close();
    await _activities.close();
  }
}

/// Stops an item between model calls once the runner is paused, so the chat
/// or a pause button doesn't wait for the rest of the item; and tells the
/// runner when each call starts and ends, for progress.
class _TrackedModel implements JsonModel {
  _TrackedModel(
    this.inner, {
    required this.paused,
    required this.onCall,
    required this.onDone,
  });

  final JsonModel inner;
  final bool Function() paused;
  final void Function(String stage, int maxTokens) onCall;
  final void Function() onDone;

  @override
  String get modelName => inner.modelName;

  @override
  Future<Map<String, Object?>> json({
    required String stage,
    required List<LlmMessage> messages,
    required Map<String, Object?> schema,
    required int maxTokens,
    double temperature = 0.2,
  }) async {
    if (paused()) throw LlmCancelledException();
    onCall(stage, maxTokens);
    try {
      return await inner.json(
        stage: stage,
        messages: messages,
        schema: schema,
        maxTokens: maxTokens,
        temperature: temperature,
      );
    } finally {
      onDone();
    }
  }
}
