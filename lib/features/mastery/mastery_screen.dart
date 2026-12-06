import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../study/study_controllers.dart';

import '../library/library_controllers.dart';
import 'mastery_view.dart';

/// A document's mastery map, opened from the Study tab.
class MasteryScreen extends ConsumerWidget {
  const MasteryScreen({super.key, required this.documentId});

  final int documentId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = (ref.watch(documentsProvider).value ?? const [])
        .where((d) => d.id == documentId)
        .firstOrNull
        ?.title;
    final canStudy =
        ref.watch(studyOverviewProvider(documentId)).value?.canStudy ?? false;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Mastery'),
            if (title != null)
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
      ),
      body: MasteryView(documentId: documentId),
      bottomNavigationBar: canStudy
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  Tokens.gutter,
                  8,
                  Tokens.gutter,
                  12,
                ),
                child: FilledButton.icon(
                  onPressed: () => context.go('/study/session?doc=$documentId'),
                  icon: const Icon(Icons.play_arrow_rounded, size: 22),
                  label: const Text('Study this document'),
                ),
              ),
            )
          : null,
    );
  }
}
