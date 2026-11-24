/// Models the app offers to download. The user picks one; the app does not
/// recommend any.
library;

class ModelSpec {
  const ModelSpec({
    required this.id,
    required this.name,
    required this.source,
    required this.sizeBytes,
    required this.summary,
    this.legacySources = const [],
  });

  /// Earlier files of this model the app may have downloaded (Q4_K_M, before
  /// the switch to Q4_0); still recognized as this model.
  final List<String> legacySources;

  final String id;
  final String name;

  /// llamadart model source, such as `hf://owner/repo/file.gguf`.
  final String source;
  final int sizeBytes;

  final String summary;

  String get fileName => source.split('/').last;
}

/// The Qwen3.5 models first, largest to smallest, then the alternatives. All
/// are instruct models quantized to Q4_0 by unsloth: llama.cpp repacks Q4_0 into
/// faster ARM CPU kernels, and its Adreno OpenCL backend is tuned for it.
/// Q4_K_M, used before, is often slower on phones.
const List<ModelSpec> modelCatalog = [
  ModelSpec(
    id: 'qwen3.5-4b',
    name: 'Qwen3.5 4B',
    source: 'hf://unsloth/Qwen3.5-4B-GGUF/Qwen3.5-4B-Q4_0.gguf',
    legacySources: ['hf://unsloth/Qwen3.5-4B-GGUF/Qwen3.5-4B-Q4_K_M.gguf'],
    sizeBytes: 2583221408,
    summary: 'The best questions, and the slowest.',
  ),
  ModelSpec(
    id: 'qwen3.5-2b',
    name: 'Qwen3.5 2B',
    source: 'hf://unsloth/Qwen3.5-2B-GGUF/Qwen3.5-2B-Q4_0.gguf',
    legacySources: ['hf://unsloth/Qwen3.5-2B-GGUF/Qwen3.5-2B-Q4_K_M.gguf'],
    sizeBytes: 1214873856,
    summary: 'Good questions at a middle speed.',
  ),
  ModelSpec(
    id: 'qwen3.5-0.8b',
    name: 'Qwen3.5 0.8B',
    source: 'hf://unsloth/Qwen3.5-0.8B-GGUF/Qwen3.5-0.8B-Q4_0.gguf',
    legacySources: ['hf://unsloth/Qwen3.5-0.8B-GGUF/Qwen3.5-0.8B-Q4_K_M.gguf'],
    sizeBytes: 507154688,
    summary: 'The fastest, with the weakest questions.',
  ),
  // Alternatives when the Qwen3.5 models feel slow.
  ModelSpec(
    id: 'qwen3-1.7b',
    name: 'Qwen3 1.7B',
    source: 'hf://unsloth/Qwen3-1.7B-GGUF/Qwen3-1.7B-Q4_0.gguf',
    sizeBytes: 1056782912,
    summary: 'An older design that can run faster than Qwen3.5 2B.',
  ),
  ModelSpec(
    id: 'gemma3-1b',
    name: 'Gemma 3 1B',
    source: 'hf://unsloth/gemma-3-1b-it-GGUF/gemma-3-1b-it-Q4_0.gguf',
    sizeBytes: 721918496,
    summary: 'Small and fast, with natural wording.',
  ),
];

ModelSpec? modelSpecById(String id) {
  for (final spec in modelCatalog) {
    if (spec.id == id) return spec;
  }
  return null;
}

/// "2.7 GB" style size for display.
String formatBytes(int bytes) {
  if (bytes >= 1000000000) return '${(bytes / 1e9).toStringAsFixed(1)} GB';
  if (bytes >= 1000000) return '${(bytes / 1e6).toStringAsFixed(0)} MB';
  if (bytes >= 1000) return '${(bytes / 1e3).toStringAsFixed(0)} KB';
  return '$bytes B';
}

/// Models under this size (the 0.8B and Gemma 3 1B) get smaller jobs and more
/// checking: they write quickly but are less reliable on long, many-part
/// requests.
const int smallModelBytes = 900 * 1000 * 1000;

/// Whether the catalog model stored in [fileName] is a small one. Models the
/// catalog doesn't know are not.
bool isSmallModelFile(String? fileName) {
  if (fileName == null) return false;
  for (final spec in modelCatalog) {
    if (spec.fileName == fileName ||
        spec.legacySources.any((s) => s.endsWith('/$fileName'))) {
      return spec.sizeBytes < smallModelBytes;
    }
  }
  return false;
}
