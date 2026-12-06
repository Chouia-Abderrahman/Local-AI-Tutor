import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/app.dart';
import '../../app/appearance.dart';
import '../../app/theme.dart';
import '../../app/ui.dart';
import '../backup/backup_controllers.dart';
import '../model/model_controllers.dart';
import '../web/web_controllers.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final model = ref.watch(activeModelProvider);
    final installed = ref.watch(installedModelsProvider).value ?? const [];
    final web = ref.watch(webSettingsProvider).value;
    final backup = ref.watch(backupControllerProvider);
    final defaultName = model.path == null
        ? null
        : installed.where((m) => m.path == model.path).firstOrNull?.name ??
              model.fileName;
    final modelStatus = switch (model) {
      ActiveModelState(path: null) => 'Not set up',
      _ => '$defaultName, ${plural(installed.length, 'model')} on this phone',
    };
    final chevron = Icon(
      Icons.chevron_right,
      size: 20,
      color: context.colors.muted,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Tokens.gutter, 8, Tokens.gutter, 32),
        children: [
          const ThemePicker(),
          const SizedBox(height: 16),
          PanelList(
            children: [
              PanelRow(
                leading: const Icon(Icons.memory),
                title: const Text('AI models'),
                subtitle: Text(modelStatus),
                trailing: chevron,
                onTap: () => context.go('/settings/model'),
              ),
              PanelRow(
                leading: const Icon(Icons.public),
                title: const Text('Web access'),
                subtitle: Text(
                  web?.enabled ?? false ? 'On, asked once per document' : 'Off',
                ),
                trailing: chevron,
                onTap: () => context.go('/settings/web'),
              ),
              PanelRow(
                leading: const Icon(Icons.backup_outlined),
                title: const Text('Backup and restore'),
                subtitle: Text(switch (backup) {
                  BackupState(interval: BackupInterval.off) =>
                    'Automatic backups off',
                  BackupState(:final interval) =>
                    'Backed up ${interval.label.toLowerCase()}',
                }),
                trailing: chevron,
                onTap: () => context.go('/settings/backup'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          PanelList(
            children: [
              PanelRow(
                leading: const Icon(Icons.info_outline),
                title: const Text('About ${StudyApp.name}'),
                subtitle: const Text('Version ${StudyApp.version}'),
                trailing: chevron,
                onTap: () => showAboutDialog(
                  context: context,
                  applicationName: StudyApp.name,
                  applicationVersion: StudyApp.version,
                  applicationIcon: const AppMark(size: 44, badge: true),
                  children: const [
                    Text(
                      'Turns your documents into verified study cards, '
                      'answers questions about them and tracks what you know, '
                      'with an AI model that runs on this phone. Your '
                      'documents never leave it; the network is used only to '
                      'download models and, if you allow it, for web lookups.',
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// System, light or dark, and the accent color.
class ThemePicker extends ConsumerWidget {
  const ThemePicker({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeModeProvider);
    final accent = ref.watch(accentProvider);
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<ThemeMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: ThemeMode.system,
                icon: Icon(Icons.brightness_auto_outlined, size: 18),
                label: Text('System'),
              ),
              ButtonSegment(
                value: ThemeMode.light,
                icon: Icon(Icons.light_mode_outlined, size: 18),
                label: Text('Light'),
              ),
              ButtonSegment(
                value: ThemeMode.dark,
                icon: Icon(Icons.dark_mode_outlined, size: 18),
                label: Text('Dark'),
              ),
            ],
            selected: {mode},
            onSelectionChanged: (s) =>
                ref.read(themeModeProvider.notifier).set(s.single),
          ),
          const SizedBox(height: 16),
          Text('Accent', style: context.text.titleSmall),
          const SizedBox(height: 10),
          Row(
            children: [
              for (final option in AccentColor.values) ...[
                if (option != AccentColor.values.first)
                  const SizedBox(width: 10),
                Expanded(
                  child: _AccentSwatch(
                    accent: option,
                    selected: option == accent,
                    onTap: () => ref.read(accentProvider.notifier).set(option),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

/// One accent choice: a dot of the color on a wash of it.
class _AccentSwatch extends StatelessWidget {
  const _AccentSwatch({
    required this.accent,
    required this.selected,
    required this.onTap,
  });

  final AccentColor accent;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final color = accent.resolve(brightness);
    return Semantics(
      button: true,
      selected: selected,
      label: '${accent.label} accent',
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 44,
          decoration: BoxDecoration(
            color: color.withValues(alpha: selected ? 0.22 : 0.10),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? color : Colors.transparent,
              width: 1.6,
            ),
          ),
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: selected ? 20 : 16,
              height: selected ? 20 : 16,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: selected
                  ? Icon(
                      Icons.check_rounded,
                      size: 13,
                      color: accent.onResolve(brightness),
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
