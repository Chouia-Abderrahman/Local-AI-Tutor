import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;

import '../../app/theme.dart';
import '../../app/ui.dart';
import '../../core/db/database.dart';
import '../model/model_setup_banner.dart';
import '../../core/generate/chunk_generator.dart' show MoreKind, QuestionType;
import 'library_controllers.dart';

class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(importControllerProvider, (previous, next) {
      final messenger = ScaffoldMessenger.of(context);
      final result = next.result;
      if (result != null) {
        final scanned = result.nearlyEmptyPages.length;
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              'Imported ${next.fileName}: '
              '${plural(result.sections, 'section')}.'
              '${scanned > 0 ? ' ${plural(scanned, 'page')} had no text.' : ''}',
            ),
          ),
        );
        ref.read(importControllerProvider.notifier).acknowledge();
        context.go('/library/doc/${result.documentId}');
      } else if (next.error != null) {
        messenger.showSnackBar(
          SnackBar(content: Text('Import failed: ${next.error}')),
        );
        ref.read(importControllerProvider.notifier).acknowledge();
      }
    });

    final importState = ref.watch(importControllerProvider);
    final documents = ref.watch(documentsProvider);
    void import() =>
        ref.read(importControllerProvider.notifier).pickAndImport();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Documents'),
        actions: const [ModelStatusButton(), SizedBox(width: 8)],
      ),
      floatingActionButton: switch (documents) {
        AsyncData(:final value) when value.isNotEmpty =>
          FloatingActionButton.extended(
            onPressed: importState.busy ? null : import,
            icon: const Icon(Icons.add, size: 20),
            label: const Text('Import'),
          ),
        _ => null,
      },
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Tokens.gutter, 4, Tokens.gutter, 96),
        children: [
          const ModelSetupBanner(),
          if (importState.busy) _ImportProgress(state: importState),
          switch (documents) {
            AsyncData(:final value) when value.isEmpty => EmptyState(
              mark: true,
              title: 'Your study shelf is empty',
              body:
                  'Import a PDF, a text file or Markdown notes. Questions, '
                  'flashcards and answers are written on this phone; nothing '
                  'is uploaded.',
              action: FilledButton.icon(
                onPressed: importState.busy ? null : import,
                icon: const Icon(Icons.add, size: 20),
                label: const Text('Import a document'),
              ),
            ),
            AsyncData(:final value) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 6, 2, 12),
                  child: Text(
                    'Open a document to generate questions from it. Studying '
                    'happens on the Study tab.',
                    style: context.text.bodySmall,
                  ),
                ),
                PanelList(
                  children: [for (final doc in value) _DocumentRow(doc)],
                ),
              ],
            ),
            AsyncError(:final error) => Text(
              'Could not load documents: $error',
            ),
            _ => const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            ),
          },
        ],
      ),
    );
  }
}

class _ImportProgress extends StatelessWidget {
  const _ImportProgress({required this.state});

  final ImportState state;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Importing ${state.fileName}',
                  style: context.text.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ThinBar(value: state.fraction ?? 0),
          const SizedBox(height: 6),
          Text(state.stage ?? '', style: context.text.bodySmall),
        ],
      ),
    ),
  );
}

class _DocumentRow extends ConsumerWidget {
  const _DocumentRow(this.doc);

  final StudyDocument doc;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final types = doc.status == 'ready'
        ? ref.watch(questionTypesProvider.select((all) => all.value?[doc.id]))
        : null;
    final extension = doc.sourcePath == null
        ? 'PDF'
        : p.extension(doc.sourcePath!).replaceFirst('.', '').toUpperCase();
    final failed = doc.status == 'failed';
    final language = doc.language == null || doc.language == 'und'
        ? ''
        : ' · ${doc.language!.toUpperCase()}';
    final subtitle = switch (doc.status) {
      'ready' =>
        '${plural(doc.pageCount, 'page')}$language · '
            'added ${shortDate(doc.importedAt)}',
      'failed' => 'Import failed: ${doc.errorMessage ?? 'unknown error'}',
      _ => 'Importing…',
    };
    return PanelRow(
      padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
      leading: FileGlyph(
        label: extension.isEmpty ? 'DOC' : extension,
        failed: failed,
      ),
      title: Text(doc.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
          if (doc.status == 'ready') _QuestionMix(types ?? const {}),
        ],
      ),
      trailing: Icon(
        Icons.chevron_right,
        size: 20,
        color: context.colors.muted,
      ),
      onTap: () => context.go('/library/doc/${doc.id}'),
    );
  }
}

/// A document's questions by type: one bar split by share, and the counts.
class _QuestionMix extends StatelessWidget {
  const _QuestionMix(this.counts);

  /// Question type name to count.
  final Map<String, int> counts;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final kinds = [
      for (final kind in MoreKind.values)
        if ((counts[kind.type.name] ?? 0) > 0)
          (
            label: kind.label.toLowerCase(),
            count: counts[kind.type.name]!,
            color: switch (kind.type) {
              QuestionType.mcq => colors.accent,
              QuestionType.flashcard => context.scheme.onSurface.withValues(
                alpha: 0.62,
              ),
              QuestionType.cloze => colors.faint,
            },
          ),
    ];
    if (kinds.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          'No questions yet',
          style: context.text.bodySmall?.copyWith(color: colors.faint),
        ),
      );
    }
    final total = kinds.fold(0, (n, k) => n + k.count);
    final figures = context.text.labelMedium?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            label: [for (final k in kinds) '${k.count} ${k.label}'].join(', '),
            excludeSemantics: true,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: SizedBox(
                height: 5,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, k) in kinds.indexed) ...[
                      if (i > 0)
                        SizedBox(
                          width: 2,
                          child: ColoredBox(color: colors.raised),
                        ),
                      Expanded(
                        flex: k.count,
                        child: ColoredBox(color: k.color),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 7),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              for (final k in kinds)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: k.color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text('${k.count}', style: figures),
                    const SizedBox(width: 3),
                    Text(k.label, style: context.text.bodySmall),
                  ],
                ),
              if (kinds.length > 1)
                Text(
                  '$total in all',
                  style: context.text.bodySmall?.copyWith(color: colors.faint),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
