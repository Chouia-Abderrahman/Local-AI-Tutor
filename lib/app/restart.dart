import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../core/backup/backup.dart';
import 'app.dart';
import 'providers.dart';
import 'theme.dart';

/// Holds the app's state so it can be thrown away and started fresh without
/// leaving the app, which is how a restore is finished.
class AppRoot extends StatefulWidget {
  const AppRoot({super.key});

  /// Closes the database, swaps in a restore if one is waiting, and starts
  /// the app over on the Study tab.
  static Future<void> restart(BuildContext context) =>
      context.findAncestorStateOfType<_AppRootState>()!._restart();

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> {
  var _container = ProviderContainer();
  var _generation = 0;
  var _restarting = false;

  Future<void> _restart() async {
    if (_restarting) return;
    // Take every screen down first so nothing reads the database while it
    // closes and its file is replaced.
    setState(() => _restarting = true);
    await WidgetsBinding.instance.endOfFrame;
    final old = _container;
    final db = old.read(databaseProvider);
    // Disposing cancels every query stream; the database only finishes
    // closing once nothing listens to it.
    old.dispose();
    try {
      // If it still won't close, leave the restore for the next launch
      // rather than replace a file that is open.
      await db.close().timeout(const Duration(seconds: 10));
      if (await Backups.applyPending(await getApplicationSupportDirectory())) {
        debugPrint('Restored a backup.');
      }
    } on Object catch (error) {
      debugPrint('Restore failed: $error');
    }
    if (!mounted) return;
    setState(() {
      _container = ProviderContainer();
      _generation++;
      _restarting = false;
    });
  }

  @override
  void dispose() {
    _container.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_restarting) {
      final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
      return ColoredBox(color: dark ? Brand.ink : Colors.white);
    }
    return UncontrolledProviderScope(
      container: _container,
      child: StudyApp(key: ValueKey(_generation)),
    );
  }
}
