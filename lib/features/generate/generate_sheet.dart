import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../app/ui.dart';
import '../../core/generate/chunk_generator.dart';
import '../../core/generate/estimate.dart';
import '../../core/generate/profile.dart';
import '../../core/llm/model_catalog.dart';
import '../library/library_controllers.dart';
import '../model/model_controllers.dart';
import '../model/model_picker.dart';
import 'external_ai_sheet.dart';
import 'generate_controllers.dart';

/// Opens the sheet to start generating questions for a document, or for one
/// section and its subsections.
Future<void> showGenerateSheet(
  BuildContext context, {
  required int documentId,
  int? sectionId,
  String? sectionTitle,
}) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  builder: (context) => _GenerateSheet(
    documentId: documentId,
    sectionId: sectionId,
    sectionTitle: sectionTitle,
  ),
);

class _GenerateSheet extends ConsumerStatefulWidget {
  const _GenerateSheet({
    required this.documentId,
    this.sectionId,
    this.sectionTitle,
  });

  final int documentId;
  final int? sectionId;
  final String? sectionTitle;

  @override
  ConsumerState<_GenerateSheet> createState() => _GenerateSheetState();
}

class _GenerateSheetState extends ConsumerState<_GenerateSheet> {
  Quality _quality = Quality.standard;
  final Set<Depth> _depths = {Depth.recall, Depth.understand};
  bool _starting = false;

  /// First pass: which kinds to write for each fact (at least one).
  final Set<MoreKind> _kinds = {...MoreKind.values};

  /// True: add more of [_moreKind] to facts that already have questions.
  bool _adding = false;
  MoreKind _moreKind = MoreKind.mcq;
  int _perFact = 1;

  /// Null on the first pass.
  MoreKind? get _more => _adding ? _moreKind : null;

  /// Whether the Quality and question-depth settings matter: only multiple
  /// choice is checked by the model.
  bool get _usesQuality =>
      _adding ? _moreKind == MoreKind.mcq : _kinds.contains(MoreKind.mcq);

  /// Flashcards and blanks need no checking by the model, so Quick does.
  Quality get _effectiveQuality {
    if (!_usesQuality) return Quality.quick;
    return _quality == Quality.quick ? Quality.standard : _quality;
  }

  @override
  Widget build(BuildContext context) {
    final model = ref.watch(documentModelProvider(widget.documentId));
    final quality = _effectiveQuality;
    var profile = GenerationProfile.preset(quality, depths: _depths);
    if (isSmallModelFile(model.path?.split('/').last)) {
      profile = profile.forSmallModel();
    }
    if (!_adding) {
      profile = profile.withKinds(
        multipleChoice: _kinds.contains(MoreKind.mcq),
        flashcards: _kinds.contains(MoreKind.flashcard),
        clozes: _kinds.contains(MoreKind.cloze),
      );
    }
    final speed = ref.watch(modelSpeedProvider(model.path));
    final tokens = ref.watch(chunkTokensProvider(widget.documentId));

    String? estimate;
    var measured = true;
    var passages = 0;
    if (speed case AsyncData(value: final s)) {
      if (tokens case AsyncData(value: final bySection)) {
        final scope = widget.sectionId == null
            ? bySection.values.expand((t) => t).toList()
            : bySection[widget.sectionId] ?? const <int>[];
        passages = scope.length;
        estimate = approxDuration(
          _more == null
              ? estimateGeneration(
                  chunkTokens: scope,
                  profile: profile,
                  speed: s,
                )
              : estimateMore(
                  chunkTokens: scope,
                  kind: _more!,
                  perFact: _perFact,
                  profile: profile,
                  speed: s,
                ),
        );
        measured = s.measured;
      }
    }

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          Tokens.gutter,
          0,
          Tokens.gutter,
          12 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Generate questions', style: context.text.titleLarge),
              const SizedBox(height: 2),
              Text(
                widget.sectionTitle == null
                    ? 'Whole document'
                    : 'Section: ${widget.sectionTitle}',
                style: context.text.bodySmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SectionLabel('What to generate'),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, label: Text('First time')),
                  ButtonSegment(value: true, label: Text('Add more')),
                ],
                selected: {_adding},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() => _adding = s.single),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final kind in MoreKind.values)
                    if (_adding)
                      ChoiceChip(
                        label: Text(kind.label),
                        selected: _moreKind == kind,
                        onSelected: (_) => setState(() => _moreKind = kind),
                      )
                    else
                      FilterChip(
                        label: Text(kind.label),
                        selected: _kinds.contains(kind),
                        onSelected: (on) => setState(() {
                          on ? _kinds.add(kind) : _kinds.remove(kind);
                        }),
                      ),
                ],
              ),
              const SizedBox(height: 6),
              Text(switch (_more) {
                null =>
                  _kinds.isEmpty
                      ? 'Pick at least one kind.'
                      : 'Finds the facts, then writes only the kinds you '
                            'picked for them. You can add the others later.',
                MoreKind.mcq =>
                  'Adds multiple-choice questions to facts that already have '
                      'some, worded differently. The old ones stay.',
                MoreKind.flashcard =>
                  'Adds flashcards that ask about each fact from another '
                      'angle.',
                MoreKind.cloze =>
                  'Blanks other key words of each fact\'s sentence.',
              }, style: context.text.bodySmall),
              if (!_adding || _moreKind == MoreKind.mcq) ...[
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(
                        Icons.hourglass_bottom_rounded,
                        size: 16,
                        color: context.colors.accent,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Multiple choice is the slowest to generate: each '
                        'question needs three convincing wrong answers. '
                        'Flashcards and fill in the blank are much quicker.',
                        style: context.text.bodySmall,
                      ),
                    ),
                  ],
                ),
              ],
              if (_more != null) ...[
                const SectionLabel('More per fact'),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 1, label: Text('1')),
                    ButtonSegment(value: 2, label: Text('2')),
                    ButtonSegment(value: 3, label: Text('3')),
                  ],
                  selected: {_perFact},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) =>
                      setState(() => _perFact = s.single),
                ),
              ],
              if (_usesQuality) ...[
                const SectionLabel('Quality'),
                SegmentedButton<Quality>(
                  segments: [
                    for (final q in Quality.values)
                      ButtonSegment(
                        value: q,
                        label: Text(q.label),
                        enabled: q != Quality.quick,
                      ),
                  ],
                  selected: {quality},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) =>
                      setState(() => _quality = s.single),
                ),
                const SizedBox(height: 6),
                Text(quality.summary, style: context.text.bodySmall),
                const SectionLabel('Kinds of questions'),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final depth in Depth.values)
                      FilterChip(
                        label: Text(depth.label),
                        selected:
                            _depths.contains(depth) &&
                            depth.minimumQuality.index <= quality.index,
                        onSelected: depth.minimumQuality.index > quality.index
                            ? null
                            : (on) => setState(() {
                                on ? _depths.add(depth) : _depths.remove(depth);
                              }),
                      ),
                  ],
                ),
                if (quality.index < Quality.thorough.index)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      quality == Quality.quick
                          ? 'Quick has no multiple choice, which sessions lean '
                                'on; Standard and up add it. Apply needs '
                                'Standard; Analyze needs Thorough.'
                          : 'Analyze needs Thorough.',
                      style: context.text.bodySmall,
                    ),
                  ),
              ],
              const SizedBox(height: 16),
              Panel(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    PanelRow(
                      leading: Icon(
                        Icons.memory,
                        size: 18,
                        color: context.colors.accent,
                      ),
                      title: Text(model.name),
                      subtitle: Text(
                        model.origin == ModelOrigin.document
                            ? 'Chosen for this document'
                            : 'App default',
                      ),
                      trailing: Text(
                        'Change',
                        style: context.text.labelMedium?.copyWith(
                          color: context.scheme.secondary,
                        ),
                      ),
                      onTap: () =>
                          pickDocumentModel(context, ref, widget.documentId),
                    ),
                    const Divider(),
                    PanelRow(
                      leading: Icon(
                        Icons.schedule,
                        size: 18,
                        color: context.colors.muted,
                      ),
                      title: Text(
                        estimate == null
                            ? 'Estimating…'
                            : '${plural(passages, 'passage')} · $estimate',
                      ),
                      subtitle: Text(
                        measured
                            ? 'From this model\'s speed test. Cards appear as '
                                  'each passage is done.'
                            : 'A rough guess: run the speed test in '
                                  'Settings → AI models for a better one.',
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () => showExternalAiSheet(
                  context,
                  documentId: widget.documentId,
                  sectionId: widget.sectionId,
                ),
                icon: const Icon(Icons.bolt, size: 18),
                label: const Text('Use ChatGPT or Claude instead'),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed:
                    _starting ||
                        model.path == null ||
                        (!_adding && _kinds.isEmpty)
                    ? null
                    : () => _start(profile),
                child: Text(
                  model.path == null ? 'Set up a model first' : 'Start',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _start(GenerationProfile profile) async {
    setState(() => _starting = true);
    final jobId = await ref
        .read(generationRunnerProvider)
        .start(
          documentId: widget.documentId,
          profile: profile,
          sectionIds: widget.sectionId == null ? null : [widget.sectionId!],
          more: _more,
          perFact: _perFact,
        );
    if (!mounted) return;
    Navigator.pop(context);
    if (jobId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _more == null
                ? 'Nothing to generate in this part.'
                : 'No facts here yet. Generate everything for this part '
                      'first.',
          ),
        ),
      );
    }
  }
}
