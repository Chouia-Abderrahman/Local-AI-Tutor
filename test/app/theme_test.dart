import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_study_assistant/app/appearance.dart';
import 'package:pdf_study_assistant/app/providers.dart';
import 'package:pdf_study_assistant/app/theme.dart';
import 'package:pdf_study_assistant/core/db/database.dart';

/// WCAG contrast ratio of two opaque colors.
double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final (hi, lo) = la > lb ? (la, lb) : (lb, la);
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('every accent stays readable', () {
    for (final accent in AccentColor.values) {
      test(accent.label, () {
        for (final theme in [AppTheme.light(accent), AppTheme.dark(accent)]) {
          final scheme = theme.colorScheme;
          // Text and icons on the accent (buttons, the send arrow).
          expect(
            _contrast(scheme.onPrimary, scheme.primary),
            greaterThanOrEqualTo(4.5),
          );
          // Accent text on the page (text buttons, tabs, links).
          expect(
            _contrast(scheme.primary, scheme.surface),
            greaterThanOrEqualTo(4.5),
          );
        }
      });
    }
  });

  testWidgets('a filled icon button draws its icon in onPrimary', (
    tester,
  ) async {
    final theme = AppTheme.dark();
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: IconButton.filled(
            icon: const Icon(Icons.arrow_upward),
            onPressed: () {},
          ),
        ),
      ),
    );
    final icon = tester.widget<RichText>(
      find.descendant(
        of: find.byIcon(Icons.arrow_upward),
        matching: find.byType(RichText),
      ),
    );
    expect(icon.text.style?.color, theme.colorScheme.onPrimary);
  });

  test('the chosen accent is saved and comes back', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    ProviderContainer container() =>
        ProviderContainer(overrides: [databaseProvider.overrideWithValue(db)]);

    final first = container();
    expect(first.read(accentProvider), AccentColor.amber);
    await first.read(accentProvider.notifier).set(AccentColor.rose);
    first.dispose();

    final second = container();
    addTearDown(second.dispose);
    second.read(accentProvider);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(second.read(accentProvider), AccentColor.rose);
  });
}
