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
    this.customFolder = false,
  });

  /// The user picked [folder]; otherwise it is the default.
  final bool customFolder;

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
    bool? customFolder,
  }) => BackupState(
    customFolder: customFolder ?? this.customFolder,
    interval: interval ?? this.interval,
    last: last ?? this.last,
    folder: folder ?? this.folder,
    busy: busy == null ? this.busy : busy(),
    error: error == null ? this.error : error(),
    restorePending: restorePending ?? this.restorePending,
  );
}

/// Whether files can be written in [folder]. Android lets apps write only
/// to some shared folders (Download, Documents) without asking for access to
/// all files.
Future<bool> canWrite(Directory folder) async {
  try {
    await folder.create(recursive: true);
    final probe = File(p.join(folder.path, '.write-test'));
    await probe.writeAsString('');
    await probe.delete();
    return true;
  } on FileSystemException {
    return false;
  }
}

/// The default folder automatic backups go to: on Android the shared Download
/// folder, which outlives the app; on iPhone the app's Documents folder,
/// which the Files app shows.
Future<Directory> backupFolder() async {
  if (Platform.isAndroid) {
    final external = await getExternalStorageDirectory();
    final root = external?.path.split('/Android/').first;
    if (root != null) {
      final shared = Directory(p.join(root, 'Download', 'Local AI Tutor'));
      // Older Android needs a permission for shared folders; use the app's
      // own external folder instead.
      if (await canWrite(shared)) return shared;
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
  static const folderKey = 'backup_folder';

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
    var custom = false;
    try {
      final dir = await _folder();
      folder = dir.path;
      custom = dir.path == await db.getSetting(folderKey);
    } on Object catch (error) {
      debugPrint('Backup folder: $error');
    }
    if (!ref.mounted) return;
    state = state.copyWith(
      interval: interval,
      last: last,
      folder: folder,
      customFolder: custom,
      restorePending: pending,
    );
  }

  /// The folder picked in the app if it can still be written to, otherwise
  /// the default one.
  Future<Directory> _folder() async {
    final picked = await ref.read(databaseProvider).getSetting(folderKey);
    if (picked != null && await canWrite(Directory(picked))) {
      return Directory(picked);
    }
    return backupFolder();
  }

  /// Lets the user pick the backups folder. Returns a message when the
  /// folder can't be used.
  Future<String?> chooseFolder() async {
    // shortcut: backups are written with dart:io, which needs a path; the
    // probe below rejects folders the path doesn't let us write to.
    // ignore: deprecated_member_use
    final path = await FilePicker.getDirectoryPath(
      dialogTitle: 'Folder for backups',
    );
    if (path == null) return null;
    if (!await canWrite(Directory(path))) {
      return Platform.isAndroid
          ? "Android doesn't let apps save to that folder. Pick one inside "
                'Download or Documents.'
          : "Backups can't be saved to that folder.";
    }
    await ref.read(databaseProvider).setSetting(folderKey, path);
    state = state.copyWith(folder: path, customFolder: true);
    return null;
  }

  /// Goes back to the default backups folder.
  Future<void> resetFolder() async {
    await ref.read(databaseProvider).setSetting(folderKey, null);
    final folder = await backupFolder();
    state = state.copyWith(folder: folder.path, customFolder: false);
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
    final folder = await _folder();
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
