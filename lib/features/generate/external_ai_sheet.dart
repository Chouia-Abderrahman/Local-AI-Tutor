import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../app/ui.dart';
import '../../core/generate/chunk_generator.dart';
import '../../core/generate/external_ai.dart';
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
  List<ExportPart>? _parts;
  int _alreadyDone = 0;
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
      var done = 0;
      for (final chunk in chunks) {
        if (await repo.hasFacts(chunk.id)) {
          done++;
          continue;
        }
        passages.add((await repo.passage(chunk.id)).$1);
      }
      if (!mounted) return;
      setState(() {
        _parts = exportParts(passages);
        _alreadyDone = done;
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
    final parts = _parts;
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
              if (_error != null)
                Text('$_error', style: context.text.bodySmall)
              else if (parts == null)
                const LinearProgressIndicator()
              else if (parts.isEmpty)
                Text(
                  _alreadyDone > 0
                      ? 'Every passage here already has questions.'
                      : 'No passages here.',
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
                  'Paste each part into a new chat, one at a time. '
                  '${_alreadyDone > 0 ? '${plural(_alreadyDone, 'passage')} that already have questions are left out. ' : ''}',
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
