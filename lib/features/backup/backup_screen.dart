import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/restart.dart';
import '../../app/theme.dart';
import '../../app/ui.dart';
import '../../core/backup/backup.dart';
import 'backup_controllers.dart';

/// The backups folder as the user finds it in a file manager.
String friendlyFolder(String path) {
  const shared = '/storage/emulated/0/';
  if (path.startsWith(shared)) return path.substring(shared.length);
  if (Platform.isIOS && path.contains('/Documents/Backups')) {
    return 'Files, On My iPhone, Local AI Tutor, Backups';
  }
  return path;
}

String _when(DateTime at) {
  final local = at.toLocal();
  final time =
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
  return '${shortDate(local)}, $time';
}

/// Export, restore and automatic backups of everything in the app.
class BackupScreen extends ConsumerWidget {
  const BackupScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(backupControllerProvider);
    final controller = ref.read(backupControllerProvider.notifier);
    final idle = state.busy == null;
    final every = switch (state.interval) {
      BackupInterval.daily => 'a day',
      _ => 'a week',
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Backup and restore')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Tokens.gutter, 4, Tokens.gutter, 32),
        children: [
          Text(
            'A backup holds everything you made here: documents, questions, '
            'study progress, conversations and settings. AI models are not '
            'included; download them again after restoring.',
            style: context.text.bodyMedium,
          ),
          if (state.busy != null) ...[
            const SizedBox(height: 16),
            Text('${state.busy}…', style: context.text.titleSmall),
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
          ],
          if (state.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                state.error!,
                style: context.text.bodyMedium?.copyWith(
                  color: context.colors.danger,
                ),
              ),
            ),
          if (state.restorePending) ...[
            const SizedBox(height: 16),
            Panel(
              borderColor: context.colors.accent,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Restore ready', style: context.text.titleSmall),
                  const SizedBox(height: 4),
                  Text(
                    'Restart the app to finish. Until then it still shows '
                    'your current data.',
                    style: context.text.bodyMedium,
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: () => AppRoot.restart(context),
                        icon: const Icon(Icons.restart_alt_rounded, size: 18),
                        label: const Text('Restart now'),
                      ),
                      TextButton(
                        onPressed: controller.cancelRestore,
                        child: const Text('Cancel restore'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          const SectionLabel('Export and restore'),
          PanelList(
            children: [
              PanelRow(
                leading: Icon(Icons.save_alt, color: context.colors.accent),
                title: const Text('Export a backup'),
                subtitle: const Text(
                  'Save one file anywhere: your phone, a cloud drive, a '
                  'computer.',
                ),
                onTap: !idle
                    ? null
                    : () async {
                        final saved = await controller.export();
                        if (saved && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Backup saved.')),
                          );
                        }
                      },
              ),
              PanelRow(
                leading: Icon(
                  Icons.settings_backup_restore,
                  color: context.colors.accent,
                ),
                title: const Text('Restore from a backup'),
                subtitle: const Text('Replaces everything on this phone.'),
                onTap: !idle ? null : () => _restore(context, ref),
              ),
            ],
          ),
          const SectionLabel('Automatic backups'),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<BackupInterval>(
                  showSelectedIcon: false,
                  segments: [
                    for (final interval in BackupInterval.values)
                      ButtonSegment(
                        value: interval,
                        label: Text(interval.label),
                      ),
                  ],
                  selected: {state.interval},
                  onSelectionChanged: idle
                      ? (s) => controller.setInterval(s.single)
                      : null,
                ),
                const SizedBox(height: 12),
                Text(
                  state.interval == BackupInterval.off
                      ? 'Turn on to save a backup to a folder on this phone '
                            'every day or week.'
                      : 'Saved when you open the app and the last one is '
                            'more than $every old. The newest '
                            '${BackupController.keep} are kept.',
                  style: context.text.bodySmall,
                ),
                if (state.folder != null) ...[
                  const SizedBox(height: 12),
                  _Fact(label: 'Folder', value: friendlyFolder(state.folder!)),
                  Padding(
                    padding: const EdgeInsets.only(left: 80),
                    child: Wrap(
                      spacing: 4,
                      children: [
                        TextButton(
                          onPressed: !idle
                              ? null
                              : () async {
                                  final problem = await controller
                                      .chooseFolder();
                                  if (problem != null && context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(problem)),
                                    );
                                  }
                                },
                          child: const Text('Change folder'),
                        ),
                        if (state.customFolder)
                          TextButton(
                            onPressed: !idle ? null : controller.resetFolder,
                            child: const Text('Use default'),
                          ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                _Fact(
                  label: 'Last backup',
                  value: state.last == null ? 'None yet' : _when(state.last!),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: !idle
                        ? null
                        : () async {
                            final path = await controller.backUpToFolder();
                            if (path != null && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Backed up to the folder.'),
                                ),
                              );
                            }
                          },
                    icon: const Icon(Icons.backup_outlined, size: 18),
                    label: const Text('Back up now'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _restore(BuildContext context, WidgetRef ref) async {
    final controller = ref.read(backupControllerProvider.notifier);
    final picked = await controller.pickBackup();
    if (picked == null || !context.mounted) return;
    final (path, manifest) = picked;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Restore this backup?'),
        content: Text(_summary(manifest)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (ok == true) await controller.restore(path);
  }

  String _summary(BackupManifest m) =>
      'Made ${_when(m.createdAt)} with version ${m.appVersion}: '
      '${plural(m.documents, 'document')} and '
      '${plural(m.questions, 'question')}.\n\n'
      'It replaces everything on this phone. Your current data is saved to '
      'the backups folder first.';
}

class _Fact extends StatelessWidget {
  const _Fact({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(width: 92, child: Text(label, style: context.text.bodySmall)),
      Expanded(child: Text(value, style: context.text.bodyMedium)),
    ],
  );
}
