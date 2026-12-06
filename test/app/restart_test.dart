import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_study_assistant/app/providers.dart';
import 'package:pdf_study_assistant/core/db/database.dart';
import 'package:pdf_study_assistant/features/library/library_controllers.dart';

void main() {
  // Restarting the app closes the database; a query stream left open by a
  // provider nobody listens to (Riverpod pauses it) used to keep the close
  // waiting forever.
  test('the database closes after its container is disposed', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    final sub = container.listen(questionTypesProvider, (_, _) {});
    await container.read(questionTypesProvider.future);
    sub.close();
    await Future<void>.delayed(Duration.zero);

    container.dispose();
    await db.close().timeout(const Duration(seconds: 2));
    // A second close waits for the same one.
    await db.close().timeout(const Duration(seconds: 1));
  });
}
