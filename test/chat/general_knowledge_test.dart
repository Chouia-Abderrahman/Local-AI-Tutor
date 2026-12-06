import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_study_assistant/app/providers.dart';
import 'package:pdf_study_assistant/core/chat/chat_service.dart';
import 'package:pdf_study_assistant/core/db/database.dart';
import 'package:pdf_study_assistant/core/ingest/importer.dart';
import 'package:pdf_study_assistant/core/llm/fake_llm_engine.dart';
import 'package:pdf_study_assistant/core/llm/llm_engine.dart';
import 'package:pdf_study_assistant/features/chat/chat_controllers.dart';
import 'package:pdf_study_assistant/features/chat/chat_screen.dart';
import 'package:pdf_study_assistant/features/model/model_use.dart';

/// Runs model work straight on the fake engine, without loading a model.
class _DirectUse extends ModelUse {
  _DirectUse(super.ref, this.engine);

  final LlmEngine engine;

  @override
  Future<T> run<T>({
    required String title,
    String? detail,
    int? documentId,
    int? threadId,
    String? modelPath,
    required Future<T> Function(LlmEngine engine) body,
  }) => body(engine);
}

void main() {
  test(
    'asking again from general knowledge answers the same question',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      final storage = Directory.systemTemp.createTempSync('general');
      addTearDown(() => storage.deleteSync(recursive: true));
      final notes = File('${storage.path}/bio.md')
        ..writeAsStringSync(
          '# Energy\n\nMitochondria produce most of the ATP in eukaryotic '
          'cells.\n',
        );
      final documentId = (await DocumentImporter(
        db: db,
        storageDir: storage,
        extractPdf: (path, {required title, onProgress}) =>
            throw UnimplementedError(),
      ).importFile(notes.path)).documentId;

      final engine = FakeLlmEngine()
        ..enqueue('The document does not seem to cover photosynthesis.')
        ..enqueue('Photosynthesis turns light into chemical energy in plants.');
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          llmEngineProvider.overrideWithValue(engine as LlmEngine),
          modelUseProvider.overrideWith((ref) => _DirectUse(ref, engine)),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });
      final repo = container.read(chatRepositoryProvider);
      final controller = container.read(chatControllerProvider.notifier);
      final thread = await repo.threadFor(documentId);
      const question = 'What is photosynthesis?';

      expect(await controller.send(documentId, thread, question), isTrue);
      var messages = await repo.messages(thread);
      expect(ReplyMeta.fromJson(messages.last.citationsJson).notFound, isTrue);

      await controller.answerFromKnowledge(documentId, thread, question);
      messages = await repo.messages(thread);
      // No second copy of the question; a second reply to it.
      expect(messages.map((m) => m.role), ['user', 'assistant', 'assistant']);
      final meta = ReplyMeta.fromJson(messages.last.citationsJson);
      expect(meta.general, isTrue);
      expect(questionBefore(messages, 2), question);
      // The model was told it may use its own knowledge, and wasn't shown the
      // reply that said the document doesn't cover it.
      final call = engine.calls.last;
      expect(call.messages.first.text, contains('your own general knowledge'));
      expect(
        call.messages.map((m) => m.text),
        isNot(contains(contains('does not seem to cover photosynthesis'))),
      );
      expect(call.userText, question);
    },
  );
}
