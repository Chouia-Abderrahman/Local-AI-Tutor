import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/llm/llm_engine.dart';
import '../model/model_controllers.dart';

/// Lets work go on after the user leaves the app on iPhone: a continued
/// processing task (iOS 26 and later), which the system shows as a Live
/// Activity with a progress bar and a button to stop it. The native side is
/// in AppDelegate.swift. Before iOS 26 there is no such thing: [started]
/// stays false and the app pauses its work instead (see `BackgroundPolicy`).
///
/// The work itself runs in the app's own isolate as usual; the task only
/// tells the system the app is busy, and says how far along it is.
class IosBackground {
  IosBackground({required this.wantsGpu}) {
    _channel.setMethodCallHandler(_fromNative);
  }

  static const _channel = MethodChannel('local_ai_tutor/background');

  /// Task updates reach the Live Activity at most this often.
  static const minInterval = Duration(seconds: 1);

  /// Whether the work uses the GPU, so the task asks the system for it.
  final bool Function() wantsGpu;

  final _changes = StreamController<void>.broadcast();
  bool _requested = false;
  bool _started = false;
  bool _gpu = false;
  _Shown? _wanted;
  _Shown? _shown;
  Timer? _throttle;
  Future<void> _pending = Future<void>.value();

  /// The system is running the task: work may go on in the background.
  bool get started => _started;

  /// The task may use the GPU in the background.
  bool get gpu => _gpu;

  /// Fires when [started] changes.
  Stream<void> get changes => _changes.stream;

  /// Shows [title] and [text] on the task, starting it if needed. [percent]
  /// is 0 to 100.
  void show(String title, String text, {int? percent}) {
    _wanted = (title: title, text: text, percent: percent);
    // The first call goes through at once; the rest wait for the next tick.
    if (_throttle != null) return;
    _schedule();
    _throttle = Timer(minInterval, () {
      _throttle = null;
      if (_wanted != null) _schedule();
    });
  }

  /// The work is over: finish the task.
  void stop() {
    _wanted = null;
    _throttle?.cancel();
    _throttle = null;
    _schedule();
  }

  void _schedule() {
    // Serialize: begin, update and end calls must not overlap.
    _pending = _pending.then((_) => _apply()).catchError((Object error) {
      debugPrint('Background task: $error');
    });
  }

  Future<void> _apply() async {
    final wanted = _wanted;
    if (wanted == null) {
      if (_requested) {
        _requested = false;
        _shown = null;
        _setStarted(false, gpu: false);
        await _call('end');
      }
      return;
    }
    if (!_requested) {
      // The system takes a task only from the foreground, in answer to
      // something the user did. Later progress ticks, which arrive in the
      // background, must not keep asking.
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      _requested =
          await _call('begin', {
            'title': wanted.title,
            'subtitle': wanted.text,
            'gpu': wantsGpu(),
          }) ??
          false;
      if (_requested) _shown = wanted;
      return;
    }
    if (wanted == _shown) return;
    await _call('update', {
      'title': wanted.title,
      'subtitle': wanted.text,
      'percent': wanted.percent,
    });
    _shown = wanted;
  }

  /// The native side: the system started the task, or ended it (the user
  /// stopped it from the Live Activity, or the system needed the resources).
  Future<Object?> _fromNative(MethodCall call) async {
    switch (call.method) {
      case 'started':
        final arguments = call.arguments;
        _setStarted(true, gpu: arguments is Map && arguments['gpu'] == true);
      case 'expired':
        _requested = false;
        _shown = null;
        _setStarted(false, gpu: false);
    }
    return null;
  }

  void _setStarted(bool started, {required bool gpu}) {
    if (_started == started && _gpu == gpu) return;
    _started = started;
    _gpu = gpu;
    if (!_changes.isClosed) _changes.add(null);
  }

  Future<bool?> _call(String method, [Map<String, Object?>? arguments]) async {
    try {
      return await _channel.invokeMethod<bool>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      debugPrint('Background task: $error');
      return null;
    }
  }

  void dispose() {
    _throttle?.cancel();
    _channel.setMethodCallHandler(null);
    unawaited(_changes.close());
  }
}

typedef _Shown = ({String title, String text, int? percent});

/// Null except on iPhone.
final iosBackgroundProvider = Provider<IosBackground?>((ref) {
  if (!Platform.isIOS) return null;
  final models = ref.read(activeModelProvider.notifier);
  final background = IosBackground(
    wantsGpu: () => models.backend == LlmBackend.metal,
  );
  ref.onDispose(background.dispose);
  return background;
});
