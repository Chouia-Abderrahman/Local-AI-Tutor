import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../app/ui.dart';
import '../../core/generate/estimate.dart';
import '../../core/generate/generation_repository.dart';
import '../../core/generate/runner.dart';
import 'generate_controllers.dart';

/// Progress of unfinished generation for a document, with pause and cancel.
class GenerationProgressCard extends ConsumerWidget {
  const GenerationProgressCard({super.key, required this.documentId});

  final int documentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobs = ref.watch(openJobsProvider(documentId)).value ?? const [];
    if (jobs.isEmpty) return const SizedBox.shrink();
    final job = jobs.first;
    final summary = ref.watch(jobSummaryProvider(job.id)).value;
    final runner = ref.watch(runnerStateProvider).value;
    final runnerNotifier = ref.read(generationRunnerProvider);
    final activity = switch (ref.watch(itemActivityProvider).value) {
      final a? when a.jobId == job.id => a,
      _ => null,
    };

    final active = runner != null && runner.working && runner.jobId == job.id;
    final paused = runner?.paused ?? false;
    final blocked = runner?.message != null && !active && !paused;
    // The runner counts a finished passage at once; the summary catches up
    // from the database a moment later.
    final done = math.max(summary?.done ?? 0, active ? runner.done : 0);
    final total = summary?.total ?? 0;
    final progress = total == 0
        ? 0.0
        : ((done + (activity?.fraction ?? 0)) / total).clamp(0.0, 1.0);
    final more = summary?.remainingByStage.keys
        .map(Stage.moreKind)
        .nonNulls
        .firstOrNull;
    final stage = more != null
        ? 'Writing more ${more.label.toLowerCase()}'
        : summary?.remainingByStage.containsKey(Stage.facts) ?? true
        ? 'Finding facts, cloze cards and flashcards'
        : 'Writing and checking multiple-choice questions';

    final String status;
    if (paused) {
      status = runner?.message ?? 'Paused.';
    } else if (blocked) {
      status = runner!.message!;
    } else if (active) {
      final left = runner.secondsLeft;
      status =
          '$stage${left == null ? '' : ' · ${approxDuration(Duration(seconds: left))} left'}';
    } else if (activity?.step == ItemActivity.loading) {
      status = 'Getting the AI model ready';
    } else {
      status = 'Waiting to start…';
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (active || activity != null)
                  const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  Icon(
                    paused ? Icons.pause_circle_outline : Icons.schedule,
                    size: 16,
                    color: context.colors.muted,
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    paused ? 'Generation paused' : 'Generating questions',
                    style: context.text.titleSmall,
                  ),
                ),
                Text(
                  '$done/$total',
                  style: context.text.labelMedium?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: context.colors.muted,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ThinBar(value: progress),
            const SizedBox(height: 8),
            Text(status, style: context.text.bodySmall),
            if (!paused && activity != null) ...[
              if (activity.heading case final heading?)
                Text(
                  heading,
                  style: context.text.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              _ActivityLine(activity: activity),
            ],
            if ((summary?.failed ?? 0) > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '${plural(summary!.failed, 'passage')} failed and '
                  '${summary.failed == 1 ? 'was' : 'were'} skipped.',
                  style: context.text.bodySmall?.copyWith(
                    color: context.colors.danger,
                  ),
                ),
              ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => runnerNotifier.cancelJob(job.id),
                  child: Text(
                    'Cancel',
                    style: TextStyle(color: context.colors.muted),
                  ),
                ),
                const SizedBox(width: 4),
                if (paused)
                  FilledButton.tonal(
                    onPressed: runnerNotifier.resume,
                    child: const Text('Resume'),
                  )
                else if (blocked)
                  FilledButton.tonal(
                    onPressed: () => context.go('/settings/model'),
                    child: const Text('Set up model'),
                  )
                else
                  OutlinedButton(
                    onPressed: runnerNotifier.pause,
                    child: const Text('Pause'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// What the model is doing right now: the step, then tokens as they are
/// written, or the seconds spent reading before the first one.
class _ActivityLine extends StatefulWidget {
  const _ActivityLine({required this.activity});

  final ItemActivity activity;

  @override
  State<_ActivityLine> createState() => _ActivityLineState();
}

class _ActivityLineState extends State<_ActivityLine> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // Reading a prompt sends no tokens; a ticking clock shows it isn't stuck.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      final a = widget.activity;
      if (a.reading || a.step == ItemActivity.loading) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  static String _label(String step) => switch (step) {
    'facts' => 'Finding facts',
    'mcq' => 'Writing multiple choice',
    'blind' => 'Checking the answers',
    'critique' => 'Reviewing the questions',
    'flashcards' => 'Writing flashcards',
    'blanks' => 'Choosing words to blank',
    _ => 'Working',
  };

  @override
  Widget build(BuildContext context) {
    final a = widget.activity;
    final seconds = DateTime.now().difference(a.since).inSeconds;
    final String text;
    if (a.step == ItemActivity.loading) {
      text = 'Loading the AI model… $seconds s';
    } else {
      final step = a.call > 0 && a.calls > 0
          ? 'Step ${a.call} of ${math.max(a.call, a.calls)} · '
          : '';
      final what = a.reading
          ? 'reading the passage… $seconds s'
          : '${a.tokens} tokens written';
      text = '$step${_label(a.step)} · $what';
    }
    return Text(
      text,
      style: context.text.bodySmall?.copyWith(
        color: context.colors.muted,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }
}
