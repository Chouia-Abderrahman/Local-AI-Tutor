import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'runner.dart';

/// Pauses generation when the app leaves the screen on a platform that would
/// cut it off there, and carries on when the user comes back.
///
/// iOS suspends an app soon after it goes to the background, and refuses GPU
/// work from it. A continued-processing task (iOS 26 and later) lets work go
/// on; without one, a model call that is cut off in the middle fails. So when
/// the app is away and [canContinue] says no, the runner pauses and the call
/// in progress is stopped; its item goes back in the queue unharmed.
class BackgroundPolicy {
  BackgroundPolicy({
    required this.runner,
    required this.canContinue,
    this.interrupt,
  });

  final GenerationRunner runner;

  /// Whether the system lets work go on while the app is away. Asked when
  /// the app leaves the screen and again on every [check].
  final bool Function() canContinue;

  /// Stops the model call in progress.
  final void Function()? interrupt;

  /// The message of the pause this policy makes, while it lasts.
  static const reason =
      'Paused while the app is in the background. It continues when you '
      'come back.';

  bool _away = false;
  bool _paused = false;
  StreamSubscription<RunnerState>? _subscription;

  /// Checks whenever the runner's state changes, so work that starts while
  /// the app is away is paused too.
  void start() {
    _subscription = runner.states.listen((_) => check());
  }

  /// Tell the policy where the app is. Only leaving the screen for good
  /// counts: `inactive` also happens when the user pulls down Control Centre.
  void lifecycleChanged(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _away = true;
        check();
      case AppLifecycleState.resumed:
        _away = false;
        _resume();
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  /// Pauses if the app is away and its work can't go on. Call it when the
  /// answer of [canContinue] may have changed (the system ended the task).
  void check() {
    if (!_away || _paused) return;
    if (!runner.state.working || canContinue()) return;
    _paused = true;
    runner.pause(reason: reason);
    interrupt?.call();
  }

  void _resume() {
    if (!_paused) return;
    _paused = false;
    final state = runner.state;
    // If the user paused or resumed by hand since, their choice stands.
    if (state.paused && state.message == reason) runner.resume();
  }

  void dispose() => unawaited(_subscription?.cancel());
}
