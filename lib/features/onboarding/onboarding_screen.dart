import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../app/ui.dart';
import '../library/library_controllers.dart';
import '../model/model_controllers.dart';
import '../model/model_lab_screen.dart';
import '../settings/settings_screen.dart';
import 'onboarding_controller.dart';

/// First-open setup: what the app does, an AI model, the look, and a first
/// document. Every step can be skipped and done later in Settings.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  static const _steps = 4;
  final _pages = PageController();
  int _step = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int step) {
    final still = MediaQuery.disableAnimationsOf(context);
    if (still) {
      _pages.jumpToPage(step);
    } else {
      _pages.animateToPage(
        step,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _finish({bool import = false}) async {
    await ref.read(onboardingProvider.notifier).complete();
    if (!mounted) return;
    if (import) {
      context.go('/library');
      await ref.read(importControllerProvider.notifier).pickAndImport();
    } else {
      context.go('/study');
    }
  }

  @override
  Widget build(BuildContext context) {
    final last = _step == _steps - 1;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Tokens.gutter, 8, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: _Progress(step: _step, of: _steps),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: last ? null : _finish,
                    child: Text(last ? '' : 'Skip'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pages,
                onPageChanged: (step) => setState(() => _step = step),
                children: [
                  const _Welcome(),
                  const _ModelStep(),
                  const _Page(
                    title: 'Pick a look',
                    body:
                        'Light, dark or the same as your phone, and the color '
                        'of buttons and highlights.',
                    child: ThemePicker(),
                  ),
                  _Page(
                    title: "You're set",
                    body:
                        'Import a PDF, a text file or Markdown notes. Open it '
                        'on the Documents tab to generate questions, then '
                        'study them a little each day on the Study tab.',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FilledButton.icon(
                          onPressed: () => _finish(import: true),
                          icon: const Icon(Icons.add, size: 20),
                          label: const Text('Import a document'),
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          onPressed: _finish,
                          child: const Text('Go to Study'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (!last)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Tokens.gutter,
                  8,
                  Tokens.gutter,
                  16,
                ),
                child: Row(
                  children: [
                    if (_step > 0)
                      TextButton(
                        onPressed: () => _go(_step - 1),
                        child: const Text('Back'),
                      ),
                    const Spacer(),
                    FilledButton(
                      onPressed: () => _go(_step + 1),
                      child: const Text('Next'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Where in the setup the user is: one segment per step.
class _Progress extends StatelessWidget {
  const _Progress({required this.step, required this.of});

  final int step;
  final int of;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Step ${step + 1} of $of',
    excludeSemantics: true,
    child: Row(
      children: [
        for (var i = 0; i < of; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              height: 4,
              decoration: BoxDecoration(
                color: i <= step
                    ? context.colors.accent
                    : context.colors.sunken,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ],
      ],
    ),
  );
}

/// A setup step: a headline, a paragraph and what to do.
class _Page extends StatelessWidget {
  const _Page({
    required this.title,
    required this.body,
    required this.child,
    this.top,
  });

  final String title;
  final String body;
  final Widget child;
  final Widget? top;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(Tokens.gutter, 32, Tokens.gutter, 24),
    children: [
      if (top != null) ...[top!, const SizedBox(height: 28)],
      Text(title, style: context.text.displaySmall),
      const SizedBox(height: 10),
      Text(body, style: context.text.bodyLarge),
      const SizedBox(height: 28),
      child,
    ],
  );
}

class _Welcome extends StatelessWidget {
  const _Welcome();

  @override
  Widget build(BuildContext context) => _Page(
    top: const Align(
      alignment: Alignment.centerLeft,
      child: AppMark(size: 72, badge: true),
    ),
    title: 'Study your own documents',
    body:
        'Local AI Tutor writes study questions from your PDFs and notes and '
        'schedules reviews so you remember them. It runs on this phone; your '
        'documents are never uploaded.',
    child: PanelList(
      children: [
        for (final (icon, title, body) in const [
          (
            Icons.description_outlined,
            'Import',
            'A PDF, a text file or Markdown notes.',
          ),
          (
            Icons.auto_awesome_outlined,
            'Generate',
            'Multiple choice, flashcards and fill in the blank, each checked '
                'against the text.',
          ),
          (
            Icons.school_outlined,
            'Study',
            'A few cards a day, timed so they stick.',
          ),
        ])
          PanelRow(
            leading: Icon(icon, color: context.colors.accent),
            title: Text(title),
            subtitle: Text(body),
          ),
      ],
    ),
  );
}

class _ModelStep extends ConsumerWidget {
  const _ModelStep();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(activeModelProvider);
    final installed = ref.watch(installedModelsProvider).value ?? const [];
    final name = active.path == null
        ? null
        : installed.where((m) => m.path == active.path).firstOrNull?.name ??
              active.fileName;
    void open() => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const ModelLabScreen()));
    return _Page(
      title: 'Choose an AI model',
      body:
          'Questions and answers are written by a model that runs on this '
          'phone. Download one once, 0.5 to 2.7 GB; after that it works '
          'offline. Smaller models are faster, larger ones write better '
          'questions.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (name != null)
            Panel(
              child: Row(
                children: [
                  Icon(Icons.check_circle, color: context.colors.success),
                  const SizedBox(width: 12),
                  Expanded(child: Text(name, style: context.text.titleSmall)),
                  TextButton(onPressed: open, child: const Text('Change')),
                ],
              ),
            )
          else
            FilledButton.icon(
              onPressed: open,
              icon: const Icon(Icons.download_outlined, size: 20),
              label: const Text('Choose a model'),
            ),
          const SizedBox(height: 12),
          Text(
            'Downloads keep going while you finish setting up. You can '
            'change models any time in Settings.',
            style: context.text.bodySmall,
          ),
        ],
      ),
    );
  }
}
