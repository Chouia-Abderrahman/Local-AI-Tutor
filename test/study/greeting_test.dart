import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_study_assistant/features/study/widgets/greeting.dart';

void main() {
  test('greets by time of day', () {
    expect(timeGreeting(DateTime(2026, 1, 1, 8)), 'Good morning');
    expect(timeGreeting(DateTime(2026, 1, 1, 14)), 'Good afternoon');
    expect(timeGreeting(DateTime(2026, 1, 1, 21)), 'Good evening');
  });

  testWidgets('rotates through every line without repeating one in a row', (
    tester,
  ) async {
    const lines = ['One', 'Two', 'Three'];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RotatingGreeting(
            interval: const Duration(seconds: 1),
            lines: lines,
            random: Random(1),
          ),
        ),
      ),
    );
    String shown() => tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data!)
        .last;
    final seen = <String>[shown()];
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 1));
      seen.add(shown());
    }
    expect(seen.toSet(), containsAll(lines));
    for (var i = 1; i < seen.length; i++) {
      expect(seen[i], isNot(seen[i - 1]));
    }
    await tester.pumpWidget(const SizedBox());
  });
}
