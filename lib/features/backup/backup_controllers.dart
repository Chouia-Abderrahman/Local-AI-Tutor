import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../app/app.dart';
import '../../app/providers.dart';
import '../../core/backup/backup.dart';
import '../background/background_tasks.dart';
import '../generate/generate_controllers.dart';

/// How often a backup is written to the backups folder.
enum BackupInterval {
  off('Off', null),
  daily('Daily', Duration(days: 1)),
  weekly('Weekly', Duration(days: 7));

  const BackupInterval(this.label, this.every);

  final String label;
  final Duration? every;
}

@immutable
class BackupState {
  const BackupState({
    this.interval = BackupInterval.off,
    this.last,
    this.folder,
    this.busy,
    this.error,
    this.restorePending = false,
  });

  final BackupInterval interval;

  /// When the last automatic or folder backup was written.
  final DateTime? last;

  /// Where automatic backups go.
  final String? folder;

  /// What is being done now ("Exporting", "Restoring"), or null.
  final String? busy;
  final String? error;

  /// A restore is unpacked and waits for the app to be reopened.
  final bool restorePending;

  BackupState copyWith({
    BackupInterval? interval,
    DateTime? last,
    String? folder,
    String? Function()? busy,
    String? Function()? error,
    bool? restorePending,
  }) => BackupState(
    interval: interval ?? this.interval,
    last: last ?? this.last,
    folder: folder ?? this.folder,
    busy: busy == null ? this.busy : busy(),
    error: error == null ? this.error : error(),
    restorePending: restorePending ?? this.restorePending,
  );
}

/// The folder automatic backups go to: on Android the shared Download
/// folder, which outlives the app; on iPhone the app's Documents folder,
/// which the Files app shows.
Future<Directory> backupFolder() async {
  if (Platform.isAndroid) {
    final external = await getExternalStorageDirectory();
    final root = external?.path.split('/Android/').first;
    if (root != null) {
      final shared = Directory(p.join(root, 'Download', 'Local AI Tutor'));
      try {
        await shared.create(recursive: true);
        final probe = File(p.join(shared.path, '.write-test'));
        await probe.writeAsString('');
        await probe.delete();
        return shared;
      } on FileSystemException {
        // Older Android needs a permission for shared folders; use the
        // app's own external folder instead.
      }
    }
    final own = external ?? await getApplicationSupportDirectory();
    return Directory(p.join(own.path, 'Backups')).create(recursive: true);
  }
  final documents = await getApplicationDocumentsDirectory();
  return Directory(
    p.join(documents.path, Platform.isIOS ? 'Backups' : 'Local AI Tutor'),
  ).create(recursive: true);
}

class BackupController extends Notifier<BackupState> {
  static const intervalKey = 'backup_interval';
  static const lastKey = 'backup_last';

  /// Automatic backups kept in the folder.
  static const keep = 5;

  @override
  BackupState build() {
    Future.microtask(_load);
    return const BackupState();
  }

  Future<Backups> _backups() async => Backups(
    db: ref.read(databaseProvider),
    supportDir: await getApplicationSupportDirectory(),
  );

  Future<void> _load() async {
    final db = ref.read(databaseProvider);
    final intervalName = await db.getSetting(intervalKey);
    final interval = BackupInterval.values
        .where((i) => i.name == intervalName)
        .firstOrNull;
    final last = DateTime.tryParse('${await db.getSetting(lastKey)}');
    final pending = (await _backups()).hasPending;
    String? folder;
    try {
      folder = (await backupFolder()).path;
    } on Object catch (error) {
      debugPrint('Backup folder: $error');
    }
    if (!ref.mounted) return;
    state = state.copyWith(
      interval: interval,
      last: last,
      folder: folder,
      restorePending: pending,
    );
  }

  Future<void> setInterval(BackupInterval interval) async {
    state = state.copyWith(interval: interval);
    await ref
        .read(databaseProvider)
        .setSetting(
          intervalKey,
          interval == BackupInterval.off ? null : interval.name,
        );
    await runIfDue();
  }

  Future<T?> _run<T>(String label, Future<T> Function() body) async {
    if (state.busy != null) return null;
    state = state.copyWith(busy: () => label, error: () => null);
    try {
      return await ref.read(backgroundTasksProvider.notifier).run(label, body);
    } on BackupException catch (error) {
      if (ref.mounted) state = state.copyWith(error: () => error.message);
    } on Object catch (error) {
      if (ref.mounted) state = state.copyWith(error: () => '$error');
    } finally {
      if (ref.mounted) state = state.copyWith(busy: () => null);
    }
    return null;
  }

  /// Writes a backup to the backups folder and keeps the newest few.
  /// Returns its path.
  Future<String?> backUpToFolder() => _run('Backing up', _backUpToFolder);

  Future<String> _backUpToFolder() async {
    final folder = await backupFolder();
    final now = DateTime.now();
    final path = p.join(folder.path, Backups.fileName(now));
    await (await _backups()).write(path, appVersion: StudyApp.version);
    await Backups.prune(folder, keep: keep);
    await ref.read(databaseProvider).setSetting(lastKey, now.toIso8601String());
    if (ref.mounted) state = state.copyWith(last: now, folder: folder.path);
    return path;
  }

  /// Backs up to the folder when automatic backups are on and the last one
  /// is older than the interval.
  Future<void> runIfDue() async {
    final every = state.interval.every;
    if (every == null || state.busy != null) return;
    final last = state.last;
    if (last != null && DateTime.now().difference(last) < every) return;
    await backUpToFolder();
  }

  /// Writes a backup and lets the user save it anywhere. Returns whether it
  /// was saved.
  Future<bool> export() async =>
      await _run('Exporting', () async {
        final temp = await getTemporaryDirectory();
        final name = Backups.fileName(DateTime.now());
        final path = p.join(temp.path, name);
        try {
          await (await _backups()).write(path, appVersion: StudyApp.version);
          final saved = await FilePicker.saveFile(
            dialogTitle: 'Save backup',
            fileName: name,
            bytes: await File(path).readAsBytes(),
            mimeType: 'application/zip',
          );
          return saved != null;
        } finally {
          final file = File(path);
          if (file.existsSync()) await file.delete();
        }
      }) ??
      false;

  /// Lets the user pick a backup file and returns it with what it holds.
  Future<(String, BackupManifest)?> pickBackup() async =>
      _run<(String, BackupManifest)?>('Reading backup', () async {
        final files = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['zip'],
        );
        final path = files.firstOrNull?.path;
        if (path == null) return null;
        return (path, await Backups.peek(path));
      });

  /// Saves the current data to the backups folder, then unpacks the backup
  /// at [path] to replace it when the app is next opened.
  Future<bool> restore(String path) async =>
      await _run('Restoring', () async {
        final runner = ref.read(generationRunnerProvider);
        if (runner.isActive && !runner.state.paused) {
          throw const BackupException(
            'Questions are being generated. Pause generation, then restore.',
          );
        }
        await _backUpToFolder();
        await (await _backups()).stageRestore(path);
        if (ref.mounted) state = state.copyWith(restorePending: true);
        return true;
      }) ??
      false;

  Future<void> cancelRestore() async {
    await (await _backups()).cancelPending();
    state = state.copyWith(restorePending: false);
  }
}

final backupControllerProvider =
    NotifierProvider<BackupController, BackupState>(BackupController.new);

/// Runs automatic backups: a while after launch, and when the app comes
/// back to the foreground.
final backupSchedulerProvider = Provider<void>((ref) {
  void check() =>
      unawaited(ref.read(backupControllerProvider.notifier).runIfDue());
  // Let the first screens settle before writing a backup.
  final timer = Timer(const Duration(seconds: 20), check);
  final listener = AppLifecycleListener(onResume: check);
  ref.onDispose(() {
    timer.cancel();
    listener.dispose();
  });
});
