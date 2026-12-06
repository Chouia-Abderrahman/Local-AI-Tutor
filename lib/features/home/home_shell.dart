import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../backup/backup_controllers.dart';
import '../background/keep_alive.dart';
import '../generate/background_policy.dart';
import '../generate/generate_controllers.dart';
import '../generate/power_policy.dart';
import '../model/backend_tuner.dart';

/// Bottom navigation between the four main tabs. Study comes first and is
/// where the app opens.
class HomeShell extends ConsumerWidget {
  const HomeShell({super.key, required this.shell});

  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Resume generation an earlier run of the app left unfinished.
    ref.watch(generationBootstrapProvider);
    // Keep downloads, model loading, answers and generation going when the
    // app goes to the background (Android, and iOS 26 and later).
    ref.watch(keepAliveProvider);
    // Pause generation in the background where the system won't allow it
    // (iPhone).
    ref.watch(backgroundPolicyProvider);
    // Settle a backend speed test the app died in.
    ref.read(backendTunerProvider);
    // Pause generation on low battery when not plugged in (Android).
    ref.watch(powerPolicyProvider);
    // Automatic backups, when turned on.
    ref.watch(backupSchedulerProvider);
    return Scaffold(
      body: shell,
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: context.colors.hairline)),
        ),
        child: NavigationBar(
          selectedIndex: shell.currentIndex,
          onDestinationSelected: (index) => shell.goBranch(
            index,
            initialLocation: index == shell.currentIndex,
          ),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.school_outlined),
              selectedIcon: Icon(Icons.school),
              label: 'Study',
            ),
            NavigationDestination(
              icon: Icon(Icons.collections_bookmark_outlined),
              selectedIcon: Icon(Icons.collections_bookmark),
              label: 'Documents',
            ),
            NavigationDestination(
              icon: Icon(Icons.chat_bubble_outline),
              selectedIcon: Icon(Icons.chat_bubble),
              label: 'Chat',
            ),
            NavigationDestination(
              icon: Icon(Icons.tune_outlined),
              selectedIcon: Icon(Icons.tune),
              label: 'Settings',
            ),
          ],
        ),
      ),
    );
  }
}
