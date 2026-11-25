import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_study_assistant/core/llm/model_catalog.dart';
import 'package:pdf_study_assistant/core/util/serial_queue.dart';

void main() {
  group('SerialQueue', () {
    test('runs tasks one at a time in order', () async {
      final queue = SerialQueue();
      final log = <String>[];
      Future<void> task(String name, int ms) => queue.run(() async {
        log.add('start $name');
        await Future<void>.delayed(Duration(milliseconds: ms));
        log.add('end $name');
      });
      await Future.wait([task('a', 20), task('b', 1), task('c', 5)]);
      expect(log, ['start a', 'end a', 'start b', 'end b', 'start c', 'end c']);
    });

    test(
      'a failing task reports its error and does not block the next',
      () async {
        final queue = SerialQueue();
        final failing = queue.run<int>(() async => throw StateError('boom'));
        final next = queue.run(() async => 42);
        await expectLater(failing, throwsStateError);
        expect(await next, 42);
      },
    );
  });

  test('formatBytes', () {
    expect(formatBytes(2741000000), '2.7 GB');
    expect(formatBytes(533000000), '533 MB');
  });
}
