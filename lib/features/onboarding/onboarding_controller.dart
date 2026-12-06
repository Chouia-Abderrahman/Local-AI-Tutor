import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../model/model_controllers.dart';

/// Whether the first-open setup is done. Someone who already has a model or
/// a document (an update from before setup existed) counts as done.
class OnboardingController extends AsyncNotifier<bool> {
  static const settingKey = 'onboarded';

  @override
  Future<bool> build() async {
    final db = ref.read(databaseProvider);
    if (await db.getSetting(settingKey) == 'true') return true;
    final hasModel = await db.getSetting(ActiveModel.settingKey) != null;
    final hasDocument = (await (db.select(
      db.documents,
    )..limit(1)).get()).isNotEmpty;
    if (hasModel || hasDocument) {
      await db.setSetting(settingKey, 'true');
      return true;
    }
    return false;
  }

  Future<void> complete() async {
    await ref.read(databaseProvider).setSetting(settingKey, 'true');
    state = const AsyncData(true);
  }
}

final onboardingProvider = AsyncNotifierProvider<OnboardingController, bool>(
  OnboardingController.new,
);
