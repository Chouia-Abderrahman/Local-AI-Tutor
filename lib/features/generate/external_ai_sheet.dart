import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../app/ui.dart';
import '../../core/generate/chunk_generator.dart';
import '../../core/generate/external_ai.dart';
import '../study/study_controllers.dart' show studyOverviewProvider;
import 'generate_controllers.dart';

/// Opens the sheet that exports a prompt for ChatGPT, Claude or another chat
/// AI, and imports its JSON answer.
Future<void> showExternalAiSheet(
  BuildContext context, {
  required int documentId,
  int? sectionId,
}) => showModalBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  builder: (context) =>
      _ExternalAiSheet(documentId: documentId, sectionId: sectionId),
);

class _ExternalAiSheet extends ConsumerStatefulWidget {
  const _ExternalAiSheet({required this.documentId, this.sectionId});

  final int documentId;
  final int? sectionId;

  @override
  ConsumerState<_ExternalAiSheet> createState() => _ExternalAiSheetState();
}

class _ExternalAiSheetState extends ConsumerState<_ExternalAiSheet> {
  final _answer = TextEditingController();
  List<ExportPart>? _newParts;
  List<ExportPart>? _moreParts;

  /// Export passages that already have questions, asking for more.
  bool _more = false;
  Object? _error;
  bool _importing = false;
  ImportSummary? _summary;
  int? _copied;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _answer.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final repo = ref.read(generationRepositoryProvider);
      final chunks = await repo.studyChunks(
        widget.documentId,
        widget.sectionId == null ? null : [widget.sectionId!],
      );
      final passages = <PassageInput>[];
      final done = <int>[];
      for (final chunk in chunks) {
        if (await repo.hasFacts(chunk.id)) {
          done.add(chunk.id);
        } else {
          passages.add((await repo.passage(chunk.id)).$1);
        }
      }
      final more = exportMoreParts(await morePassages(repo, done));
      if (!mounted) return;
      final firstLoad = _newParts == null;
      setState(() {
        _newParts = exportParts(passages);
        _moreParts = more;
        // Open on the kind of export there is something for.
        if (firstLoad) _more = passages.isEmpty && more.isNotEmpty;
      });
    } on Object catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  Future<void> _copy(ExportPart part) async {
    await Clipboard.setData(ClipboardData(text: part.prompt));
    if (mounted) setState(() => _copied = part.number);
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null && mounted) {
      setState(() => _answer.text = data!.text!);
    }
  }

  Future<void> _import() async {
    setState(() {
      _importing = true;
      _summary = null;
    });
    try {
      final summary = await importExternalAnswer(
        repo: ref.read(generationRepositoryProvider),
        documentId: widget.documentId,
        text: _answer.text,
      );
      if (!mounted) return;
      setState(() => _summary = summary);
      if (summary.problem == null) {
        // An import bypasses the runner whose states refresh these.
        ref
          ..invalidate(studyOverviewProvider)
          ..invalidate(sectionCountsProvider)
          ..invalidate(sectionFactsProvider);
        _answer.clear();
        _load();
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final parts = _more ? _moreParts : _newParts;
    final summary = _summary;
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
              Text('Use ChatGPT or Claude', style: context.text.titleLarge),
              const SizedBox(height: 2),
              Text(
                'A faster AI writes the questions; this app checks them. The '
                'passages you copy go to whichever chat you paste them into.',
                style: context.text.bodySmall,
              ),
              const SectionLabel('1. Copy a prompt'),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: false, label: Text('New passages')),
                  ButtonSegment(value: true, label: Text('More questions')),
                ],
                selected: {_more},
                onSelectionChanged: (s) => setState(() {
                  _more = s.single;
                  _copied = null;
                }),
              ),
              const SizedBox(height: 6),
              Text(
                _more
                    ? 'For passages that already have questions: asks for '
                          'new ones that differ from them.'
                    : 'For passages without questions yet: finds the facts '
                          'and writes every kind of question.',
                style: context.text.bodySmall,
              ),
              const SizedBox(height: 10),
              if (_error != null)
                Text('$_error', style: context.text.bodySmall)
              else if (parts == null)
                const LinearProgressIndicator()
              else if (parts.isEmpty)
                Text(
                  _more
                      ? 'No passage here has questions yet. Use New '
                            'passages first.'
                      : 'Every passage here already has questions. Use More '
                            'questions to add to them.',
                  style: context.text.bodyMedium,
                )
              else ...[
                for (final part in parts)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: OutlinedButton.icon(
                      onPressed: () => _copy(part),
                      icon: Icon(
                        _copied == part.number ? Icons.check : Icons.copy,
                        size: 18,
                      ),
                      label: Text(
                        'Part ${part.number} of ${part.total} · '
                        '${plural(part.passages, 'passage')}'
                        '${_copied == part.number ? ' · copied' : ''}',
                      ),
                    ),
                  ),
                Text(
                  'Paste each part into a new chat, one at a time.',
                  style: context.text.bodySmall,
                ),
              ],
              const SectionLabel('2. Paste the answer'),
              TextField(
                controller: _answer,
                minLines: 3,
                maxLines: 6,
                decoration: InputDecoration(
                  hintText: 'The JSON the chat replied with',
                  suffixIcon: IconButton(
                    tooltip: 'Paste',
                    icon: const Icon(Icons.content_paste),
                    onPressed: _paste,
                  ),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: _importing || _answer.text.trim().isEmpty
                    ? null
                    : _import,
                child: Text(_importing ? 'Checking…' : 'Check and import'),
              ),
              if (summary != null) ...[
                const SizedBox(height: 10),
                Text(
                  summary.problem ??
                      'Added ${plural(summary.questions, 'question')} for '
                          '${plural(summary.facts, 'fact')} in '
                          '${plural(summary.passages, 'passage')}. '
                          '${summary.rejected > 0 ? '${plural(summary.rejected, 'item')} failed the checks and were left out. ' : ''}'
                          '${summary.skipped > 0 ? '${plural(summary.skipped, 'passage')} skipped (unknown or already done).' : ''}',
                  style: context.text.bodyMedium,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
