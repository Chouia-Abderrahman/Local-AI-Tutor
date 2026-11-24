/// Models the app offers to download, and which one suits a phone.
library;

const int _gib = 1024 * 1024 * 1024;

class ModelSpec {
  const ModelSpec({
    required this.id,
    required this.name,
    required this.source,
    required this.sizeBytes,
    required this.minRamBytes,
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

  /// Smallest total device RAM (as the OS reports it) this model is
  /// recommended for. Phones sold as "8 GB" report about 7.2-7.5 GiB.
  final int minRamBytes;
  final String summary;

  String get fileName => source.split('/').last;
}

/// Ordered from largest to smallest. All are Qwen3.5 instruct models
/// (Apache-2.0), quantized to Q4_0 by unsloth: llama.cpp repacks Q4_0 into
/// faster ARM CPU kernels, and its Adreno OpenCL backend is tuned for it.
/// Q4_K_M, used before, is often slower on phones.
const List<ModelSpec> modelCatalog = [
  ModelSpec(
    id: 'qwen3.5-4b',
    name: 'Qwen3.5 4B',
    source: 'hf://unsloth/Qwen3.5-4B-GGUF/Qwen3.5-4B-Q4_0.gguf',
    legacySources: ['hf://unsloth/Qwen3.5-4B-GGUF/Qwen3.5-4B-Q4_K_M.gguf'],
    sizeBytes: 2583221408,
    minRamBytes: 6 * _gib + _gib ~/ 2,
    summary: 'Best questions. For phones with 8 GB of RAM or more.',
  ),
  ModelSpec(
    id: 'qwen3.5-2b',
    name: 'Qwen3.5 2B',
    source: 'hf://unsloth/Qwen3.5-2B-GGUF/Qwen3.5-2B-Q4_0.gguf',
    legacySources: ['hf://unsloth/Qwen3.5-2B-GGUF/Qwen3.5-2B-Q4_K_M.gguf'],
    sizeBytes: 1214873856,
    minRamBytes: 4 * _gib + _gib ~/ 2,
    summary: 'Good balance. For phones with 6 GB of RAM.',
  ),
  ModelSpec(
    id: 'qwen3.5-0.8b',
    name: 'Qwen3.5 0.8B',
    source: 'hf://unsloth/Qwen3.5-0.8B-GGUF/Qwen3.5-0.8B-Q4_0.gguf',
    legacySources: ['hf://unsloth/Qwen3.5-0.8B-GGUF/Qwen3.5-0.8B-Q4_K_M.gguf'],
    sizeBytes: 507154688,
    minRamBytes: 0,
    summary: 'Fastest but weakest. For testing and phones with little RAM.',
  ),
  // Alternatives to try when the Qwen3.5 models feel slow. They sit after the
  // 0.8B (minRamBytes 0), so [recommendedModel] never picks them: the user
  // chooses them on purpose and compares speed in the model lab.
  ModelSpec(
    id: 'qwen3-1.7b',
    name: 'Qwen3 1.7B',
    source: 'hf://unsloth/Qwen3-1.7B-GGUF/Qwen3-1.7B-Q4_0.gguf',
    sizeBytes: 1056782912,
    minRamBytes: 0,
    summary: 'To try: standard design that may run faster than Qwen3.5 2B.',
  ),
  ModelSpec(
    id: 'gemma3-1b',
    name: 'Gemma 3 1B',
    source: 'hf://unsloth/gemma-3-1b-it-GGUF/gemma-3-1b-it-Q4_0.gguf',
    sizeBytes: 721918496,
    minRamBytes: 0,
    summary: 'To try: small and fast, with natural wording.',
  ),
];

/// The largest catalog model recommended for a device with [totalRamBytes].
/// Unknown RAM gets the middle model.
ModelSpec recommendedModel(int? totalRamBytes) {
  if (totalRamBytes == null) return modelCatalog[1];
  for (final spec in modelCatalog) {
    if (totalRamBytes >= spec.minRamBytes) return spec;
  }
  return modelCatalog.last;
}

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
