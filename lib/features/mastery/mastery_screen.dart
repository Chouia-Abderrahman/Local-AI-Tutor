import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
    );
  }
}
