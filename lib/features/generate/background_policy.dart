import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter/widgets.dart'
    show WidgetsBinding, WidgetsBindingObserver;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/generate/background_policy.dart';
import '../../core/llm/llm_engine.dart';
import '../background/ios_background.dart';
import '../model/model_controllers.dart';
import 'generate_controllers.dart';

/// Pauses generation while the app is in the background on iPhone, unless
/// the system has let a continued-processing task go on (and, for a model on
/// the GPU, use it there). Watched by the home shell for the app's lifetime.
final backgroundPolicyProvider = Provider<BackgroundPolicy?>((ref) {
  final background = ref.watch(iosBackgroundProvider);
  if (background == null) return null;
  final models = ref.read(activeModelProvider.notifier);
  final policy = BackgroundPolicy(
    runner: ref.watch(generationRunnerProvider),
    canContinue: () =>
        background.started &&
        (background.gpu || models.backend != LlmBackend.metal),
    interrupt: ref.read(llmEngineProvider).cancel,
  )..start();
  final lifecycle = _Lifecycle(policy.lifecycleChanged);
  WidgetsBinding.instance.addObserver(lifecycle);
  final changes = background.changes.listen((_) => policy.check());
  ref.onDispose(() {
    WidgetsBinding.instance.removeObserver(lifecycle);
    unawaited(changes.cancel());
    policy.dispose();
  });
  return policy;
});

class _Lifecycle with WidgetsBindingObserver {
  _Lifecycle(this.onChange);

  final void Function(AppLifecycleState state) onChange;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => onChange(state);
}
