import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../app/ui.dart';
import '../../core/db/database.dart';
import '../../core/study/mastery.dart';
import '../library/library_controllers.dart';
import '../mastery/mastery_view.dart';
import '../model/model_setup_banner.dart';
import 'study_controllers.dart';
import 'widgets/greeting.dart';

/// The main tab: what is due today, overall and per document, and each
/// document's mastery map.
class StudyScreen extends ConsumerStatefulWidget {
  const StudyScreen({super.key});

  @override
  ConsumerState<StudyScreen> createState() => _StudyScreenState();
}

class _StudyScreenState extends ConsumerState<StudyScreen> {
  /// Documents picked by long press, to study together.
  final _picked = <int>{};

  void _toggle(int id) => setState(() {
    if (!_picked.remove(id)) _picked.add(id);
  });

  @override
  Widget build(BuildContext context) {
    final overview = ref.watch(studyOverviewProvider(null));
    final documents = (ref.watch(documentsProvider).value ?? const [])
        .where((d) => d.status == 'ready')
        .toList();
    final colors = context.colors;
    final picking = _picked.isNotEmpty;
    return PopScope(
      canPop: !picking,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(_picked.clear);
      },
      child: Scaffold(
        floatingActionButton: picking
            ? FloatingActionButton.extended(
                onPressed: () =>
                    context.go('/study/session?doc=${_picked.join(',')}'),
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(
                  _picked.length == 1
                      ? 'Study this document'
                      : 'Mix ${_picked.length} documents',
                ),
              )
            : null,
        floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
        body: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            onRefresh: () async => ref.invalidate(studyOverviewProvider),
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                Tokens.gutter,
                8,
                Tokens.gutter,
                picking ? 96 : 32,
              ),
              children: [
                const Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Wordmark(),
                      ),
                    ),
                    ModelStatusButton(),
                  ],
                ),
                const ModelSetupBanner(),
                const SizedBox(height: 10),
                if (picking)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${_picked.length} selected',
                          style: context.text.displaySmall,
                        ),
                      ),
                      TextButton(
                        onPressed: () => setState(_picked.clear),
                        child: const Text('Cancel'),
                      ),
                    ],
                  )
                else
                  const RotatingGreeting(),
                const SizedBox(height: 4),
                if (picking)
                  Text(
                    'Tap documents to add or remove them. Their questions are '
                    'mixed in one session.',
                    style: context.text.bodyMedium,
                  )
                else
                  Text(switch (overview) {
                    AsyncData(:final value) when value.waiting > 0 =>
                      '${plural(value.waiting, 'card')} '
                          'waiting for you',
                    AsyncData() => 'Nothing waiting right now',
                    _ => ' ',
                  }, style: context.text.bodyMedium),
                const SizedBox(height: 20),
                switch (overview) {
                  AsyncData(:final value) => Panel(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            _Ring(
                              done: value.reviewedToday,
                              waiting: value.waiting,
                            ),
                            const SizedBox(width: 20),
                            Expanded(
                              child: StatRow(
                                stats: [
                                  Stat(
                                    value: '${value.due}',
                                    label: 'Due',
                                    highlight: value.due > 0,
                                  ),
                                  Stat(
                                    value: '${value.newAvailable}',
                                    label: 'New',
                                  ),
                                  Stat(
                                    value: '${value.unseen}',
                                    label: 'Unseen',
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        if (value.canStudy)
                          FilledButton.icon(
                            onPressed: () => context.go('/study/session'),
                            icon: const Icon(
                              Icons.play_arrow_rounded,
                              size: 22,
                            ),
                            label: Text(
                              value.waiting == 0
                                  ? 'Keep studying'
                                  : 'Study everything',
                            ),
                          )
                        else
                          FilledButton.icon(
                            onPressed: () => context.go('/library'),
                            icon: const Icon(
                              Icons.description_outlined,
                              size: 19,
                            ),
                            label: const Text('Open Documents'),
                          ),
                        if (value.waiting == 0)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              !value.canStudy
                                  ? 'Import a document and generate questions '
                                        'from it on the Documents tab first.'
                                  : 'All caught up by the schedule. You can '
                                        'keep going: cards not due yet are '
                                        'offered as extra practice.',
                              style: context.text.bodySmall,
                            ),
                          ),
                      ],
                    ),
                  ),
                  AsyncError(:final error) => Text('$error'),
                  _ => const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                },
                if (documents.isNotEmpty) ...[
                  const SectionLabel('By document'),
                  for (final doc in documents) ...[
                    _DocumentStudyTile(
                      doc: doc,
                      selected: _picked.contains(doc.id),
                      picking: picking,
                      onToggle: () => _toggle(doc.id),
                    ),
                    const SizedBox(height: 12),
                  ],
                ],
                SizedBox(height: documents.isEmpty ? 0 : 4),
                Text(
                  'Questions lean on multiple choice; a card turns over when '
                  'you answer, and shows where in the text it comes from. '
                  'Unseen are questions of cards you know that haven\'t been '
                  'asked yet.',
                  textAlign: TextAlign.center,
                  style: context.text.bodySmall?.copyWith(color: colors.faint),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Today's progress as a ring: answered of answered plus still waiting.
class _Ring extends StatelessWidget {
  const _Ring({required this.done, required this.waiting});

  final int done;
  final int waiting;

  @override
  Widget build(BuildContext context) {
    final total = done + waiting;
    final progress = total == 0 ? 1.0 : done / total;
    return SizedBox.square(
      dimension: 76,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox.expand(
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(end: progress),
              duration: const Duration(milliseconds: 600),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) => CircularProgressIndicator(
                value: value,
                strokeWidth: 6,
                strokeCap: StrokeCap.round,
                backgroundColor: context.colors.sunken,
              ),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('$done', style: context.text.headlineMedium),
              Text('TODAY', style: context.text.labelSmall),
            ],
          ),
        ],
      ),
    );
  }
}

class _DocumentStudyTile extends ConsumerWidget {
  const _DocumentStudyTile({
    required this.doc,
    required this.selected,
    required this.picking,
    required this.onToggle,
  });

  final StudyDocument doc;
  final bool selected;

  /// Some document is picked: a tap adds or removes this one.
  final bool picking;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overview = ref.watch(studyOverviewProvider(doc.id)).value;
    final available = overview?.waiting ?? 0;
    final canStudy = overview?.canStudy ?? false;
    final mastery = ref.watch(masteryProvider(doc.id)).value;
    final colors = context.colors;
    return Panel(
      borderColor: selected ? colors.accent : null,
      onTap: !canStudy
          ? null
          : picking
          ? onToggle
          : () => context.go('/study/session?doc=${doc.id}'),
      onLongPress: !canStudy
          ? null
          : () {
              HapticFeedback.selectionClick();
              onToggle();
            },
      child: Row(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: selected ? colors.accent : colors.accentSoft,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              selected ? Icons.check_rounded : Icons.style_outlined,
              color: selected ? context.scheme.onPrimary : colors.accent,
              size: 22,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  doc.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.titleMedium,
                ),
                const SizedBox(height: 6),
                if (overview != null)
                  Wrap(
                    spacing: 6,
                    children: [
                      if (overview.due > 0)
                        Pill(
                          label: '${overview.due} due',
                          dense: true,
                          color: colors.accent,
                        ),
                      if (overview.newAvailable > 0)
                        Pill(
                          label: '${overview.newAvailable} new',
                          dense: true,
                          color: colors.success,
                        ),
                      if (overview.unseen > 0)
                        Pill(
                          label: '${overview.unseen} unseen',
                          dense: true,
                          color: colors.muted,
                        ),
                      if (available == 0 && canStudy)
                        Pill(label: 'Caught up · study ahead', dense: true),
                    ],
                  ),
                if (mastery != null)
                  _MasteryBar(
                    topics: mastery,
                    onTap: picking
                        ? (canStudy ? onToggle : null)
                        : () => context.go('/study/mastery/${doc.id}'),
                  ),
              ],
            ),
          ),
          if (canStudy && !picking)
            Icon(
              Icons.play_circle_fill_rounded,
              color: colors.accent,
              size: 34,
            ),
        ],
      ),
    );
  }
}

/// How much of a document is learned, in the colors of the mastery map,
/// which a tap opens.
class _MasteryBar extends StatelessWidget {
  const _MasteryBar({required this.topics, required this.onTap});

  final List<TopicMastery> topics;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final m = documentMastery(topics);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 4),
        child: Row(
          children: [
            Expanded(
              child: ThinBar(
                value: m.mastery,
                height: 6,
                color: masteryShade(
                  context,
                  started: m.started,
                  mastery: m.mastery,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              m.started
                  ? '${(m.mastery * 100).round()}% mastery'
                  : 'Mastery map',
              style: context.text.labelSmall?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Icon(Icons.chevron_right, size: 16, color: context.colors.muted),
          ],
        ),
      ),
    );
  }
}
