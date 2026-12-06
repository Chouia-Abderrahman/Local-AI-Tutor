import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_study_assistant/features/study/widgets/greeting.dart';

void main() {
  test('greets by time of day', () {
    expect(timeGreeting(DateTime(2026, 1, 1, 8)), 'Good morning');
    expect(timeGreeting(DateTime(2026, 1, 1, 14)), 'Good afternoon');
    expect(timeGreeting(DateTime(2026, 1, 1, 21)), 'Good evening');
  });

  test('each launch picks a line other than the last one', () {
    const lines = ['One', 'Two', 'Three'];
    final random = Random(3);
    var last = 'One';
    final seen = <String>{};
    for (var i = 0; i < 40; i++) {
      final line = pickGreeting(lines, last, random);
      expect(line, isNot(last));
      seen.add(line);
      last = line;
    }
    expect(seen, containsAll(lines));
    // With one line there is no choice.
    expect(pickGreeting(const ['Only'], 'Only', random), 'Only');
  });
}
