import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../services/local_store.dart';
import 'local_llama_runner.dart';
import 'storage_writer.dart';
import 'web_opfs_service.dart'
    if (dart.library.io) 'web_opfs_service_stub.dart';

// The on-device model identifiers keep their upstream names for clarity.
// ignore_for_file: constant_identifier_names

/// On-device local model identifiers.
enum GemmaModel { gemma4_e4b_it, gemma4_e2b_it, qwen3_5_4b_it }

extension GemmaModelExtension on GemmaModel {
  String get id =>
      const ['gemma-4-e4b-it', 'gemma-4-e2b-it', 'qwen-3.5-4b-it'][index];

  String get label =>
      const ['Gemma 4 E4B', 'Gemma 4 E2B', 'Qwen 3.5 4B'][index];

  String get format => const ['.gguf', '.gguf', '.gguf'][index];

  int get minRamMb => const [
    6144, // E4B Q4_K_M needs ~6GB RAM
    4096, // E2B Q4_K_M needs ~4GB RAM
    4096, // Qwen 3.5 4B Q4_K_M needs ~4GB RAM
  ][index];

  String get downloadUrl => const [
    'https://huggingface.co/unsloth/gemma-4-E4B-it-GGUF/resolve/main/gemma-4-E4B-it-Q4_K_M.gguf',
    'https://huggingface.co/unsloth/gemma-4-E2B-it-GGUF/resolve/main/gemma-4-E2B-it-Q4_K_M.gguf',
    'https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/main/Qwen3.5-4B-Q4_K_M.gguf',
  ][index];

  String get sha256 => const ['', '', ''][index];
}

/// Catalog entry for a local model.
class GemmaModelCatalogEntry {
  const GemmaModelCatalogEntry({
    required this.id,
    required this.label,
    required this.description,
    required this.minRamMb,
    required this.format,
    required this.downloadUrl,
    required this.sha256,
  });

  final GemmaModel id;
  final String label;
  final String description;
  final int minRamMb;
  final String format;
  final String downloadUrl;
  final String sha256;
}

/// Metadata about an installed model.
class InstalledModel {
  final GemmaModel id;
  final String path; // filesystem path to the .gguf file
  final int sizeMb;
  final String version;
  final DateTime installedAt;

  InstalledModel({
    required this.id,
    required this.path,
    required this.sizeMb,
    required this.version,
    DateTime? installedAt,
  }) : installedAt = installedAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
    'id': id.index,
    'path': path,
    'sizeMb': sizeMb,
    'version': version,
    'installedAt': installedAt.toIso8601String(),
  };

  factory InstalledModel.fromJson(Map<String, dynamic> json) => InstalledModel(
    id: GemmaModel.values.elementAt(json['id'] as int),
    path: json['path'] as String,
    sizeMb: (json['sizeMb'] as num?)?.toInt() ?? 0,
    version: json['version'] as String? ?? '1.0.0',
    installedAt:
        DateTime.tryParse(json['installedAt'] as String? ?? '') ??
        DateTime.now(),
  );
}

/// A locally loaded on-device model instance.
class LocalGemmaModel {
  LocalGemmaModel({required this.model, required this.path});

  final GemmaModel model;
  final String path;
}

/// Exception thrown when local Gemma generation fails or is unavailable.
class LocalGenerationException implements Exception {
  final String message;

  const LocalGenerationException(this.message);

  @override
  String toString() => 'LocalGenerationException: $message';
}

/// Token for cancelling local generation operations.
class CancelToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
  }
}

/// Callback type invoked for every generated token (streaming UI).
typedef OnTokenCallback = void Function(String token);

/// Service for managing on-device local AI models.
class LocalModelService {
  LocalModelService();

  static final LocalModelService instance = LocalModelService();

  static const String _key = 'workout_app.installed_models_v2';

  final LocalStore _localStore = LocalStore.instance;

  String? _downloadDir;
  LocalGemmaModel? _currentModel;
  DateTime? _lastUsedAt;
  bool _wifiOnly = true;
  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;

    if (kIsWeb) {
      _downloadDir = 'gemma_models';
      _initialized = true;
      return;
    }

    try {
      Directory baseDir;
      if (Platform.isAndroid) {
        final ext = await getExternalStorageDirectory();
        if (ext != null) {
          baseDir = Directory('${ext.path}/models');
        } else {
          final supportDir = await getApplicationSupportDirectory();
          baseDir = Directory('${supportDir.path}/gemma_models');
        }
      } else {
        final supportDir = await getApplicationSupportDirectory();
        baseDir = Directory('${supportDir.path}/gemma_models');
      }
      _downloadDir = baseDir.path;
      if (!await baseDir.exists()) {
        await baseDir.create(recursive: true);
      }
    } catch (_) {
      _downloadDir = 'gemma_models';
    }

    _initialized = true;
    await _loadInstalledModels();
  }

  /// Loads the list of installed models from persistence.
  Future<List<InstalledModel>> _loadInstalledModels() async {
    // Scan the download directory for known model files and merge with the
    // persisted metadata. Full filesystem scanning lands with the download flow.
    return <InstalledModel>[];
  }

  String get downloadDir => _downloadDir ?? '';

  List<GemmaModelCatalogEntry> get catalog => [
    GemmaModelCatalogEntry(
      id: GemmaModel.gemma4_e4b_it,
      label: 'Gemma 4 E4B',
      description: 'Google Gemma 4 E4B IT Q4_K_M, ~6GB RAM, strong quality',
      minRamMb: 6144,
      format: '.gguf',
      downloadUrl: 'https://huggingface.co/unsloth/gemma-4-E4B-it-GGUF/resolve/main/gemma-4-E4B-it-Q4_K_M.gguf',
      sha256: '',
    ),
    GemmaModelCatalogEntry(
      id: GemmaModel.gemma4_e2b_it,
      label: 'Gemma 4 E2B',
      description: 'Google Gemma 4 E2B IT Q4_K_M, ~4GB RAM, balanced on-device',
      minRamMb: 4096,
      format: '.gguf',
      downloadUrl: 'https://huggingface.co/unsloth/gemma-4-E2B-it-GGUF/resolve/main/gemma-4-E2B-it-Q4_K_M.gguf',
      sha256: '',
    ),
    GemmaModelCatalogEntry(
      id: GemmaModel.qwen3_5_4b_it,
      label: 'Qwen 3.5 4B',
      description: 'Qwen 3.5 4B IT Q4_K_M, ~4GB RAM, strong multilingual model',
      minRamMb: 4096,
      format: '.gguf',
      downloadUrl: 'https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/main/Qwen3.5-4B-Q4_K_M.gguf',
      sha256: '',
    ),
  ];

  /// Get model recommendation based on device RAM.
  GemmaModel? recommendModel({double? ramMb}) {
    final availableRam = ramMb ?? 4096.0;
    if (availableRam >= minRamMbFor(GemmaModel.gemma4_e4b_it)) {
      return GemmaModel.gemma4_e4b_it;
    }
    if (availableRam >= minRamMbFor(GemmaModel.gemma4_e2b_it)) {
      return GemmaModel.gemma4_e2b_it;
    }
    if (availableRam >= minRamMbFor(GemmaModel.qwen3_5_4b_it)) {
      return GemmaModel.qwen3_5_4b_it;
    }
    return null;
  }

  /// Get minimum RAM required for a model.
  int minRamMbFor(GemmaModel model) => [6144, 4096, 4096][model.index];

  /// Check if a model can run on the current device.
  bool canRun(GemmaModel model, {double? ramMb}) =>
      (ramMb ?? 4096.0) >= minRamMbFor(model);

  /// Load a model lazily. Returns the model instance or null if unavailable.
  Future<LocalGemmaModel?> loadModel(GemmaModel model) async {
    // Check if a model is already loaded for this identifier.
    if (_currentModel?.model == model && _currentModel != null) {
      _lastUsedAt = DateTime.now();
      return _currentModel;
    }

    final installed = await getInstalledModel(model);
    if (installed == null) {
      // Not installed - could trigger download, but for now return null.
      return null;
    }

    try {
      // Load the model via the on-device runtime.
      return LocalGemmaModel(model: model, path: installed.path);
    } catch (_) {
      _currentModel = null;
      _lastUsedAt = null;
      return null;
    }
  }

  /// Unload the currently loaded model when the app goes to background or
  /// after idle time.
  Future<void> maybeUnload({int minIdleMinutes = 2}) async {
    if (_currentModel == null) return;
    final lastUsed = _lastUsedAt;
    if (lastUsed == null) return;
    if (DateTime.now().difference(lastUsed).inMinutes < minIdleMinutes) {
      return;
    }
    _currentModel = null;
    _lastUsedAt = null;
  }

  /// Get persisted metadata for an installed model.
  Future<InstalledModel?> getInstalledModel(GemmaModel model) async {
    final idx = model.index;
    final raw = _localStore.readString('$_key.$idx');
    if (raw == null) return null;
    try {
      return InstalledModel.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      await _localStore.write('$_key.$idx', null);
      return null;
    }
  }

  /// Whether [model] has persisted installation metadata.
  bool isInstalled(GemmaModel model) {
    final raw = _localStore.readString('$_key.${model.index}');
    if (raw == null) return false;
    try {
      return jsonDecode(raw) is Map<String, dynamic>;
    } catch (_) {
      return false;
    }
  }

  /// The first installed model, if any.
  GemmaModel? get firstInstalledModel {
    for (final model in GemmaModel.values) {
      if (isInstalled(model)) return model;
    }
    return null;
  }

  /// Whether at least one model is available for local generation.
  bool get hasInstalledModel => firstInstalledModel != null;

  /// Persist model installation metadata.
  Future<void> saveInstalledModel(InstalledModel model) async {
    await _localStore.write(
      '$_key.${model.id.index}',
      jsonEncode(model.toJson()),
    );
  }

  /// Remove installed model metadata and physical file.
  Future<void> removeInstalledModel(GemmaModel model) async {
    final installed = await getInstalledModel(model);
    if (installed != null && !kIsWeb) {
      final file = File(installed.path);
      if (await file.exists()) {
        await file.delete();
      }
    }
    final idx = model.index;
    await _localStore.write('$_key.$idx', null);
  }

  /// Toggle WiFi-only download setting.
  Future<void> setWifiOnly(bool enabled) async {
    _wifiOnly = enabled;
  }

  /// Current WiFi-only setting.
  bool get wifiOnly => _wifiOnly;

  /// Generate text using the loaded local model via this service instance.
  Future<String> generateText({
    required GemmaModel model,
    required String prompt,
    OnTokenCallback? onTokenCallback,
    void Function(String text)? onComplete,
    CancelToken? cancel,
    Duration timeout = const Duration(seconds: 90),
    double temperature = 0.8,
    int maxTokens = 512,
    List<String> stopSequences = const [],
  }) {
    return _generateText(
      model: model,
      prompt: prompt,
      onTokenCallback: onTokenCallback,
      onComplete: onComplete,
      cancel: cancel,
      timeout: timeout,
      temperature: temperature,
      maxTokens: maxTokens,
      stopSequences: stopSequences,
    );
  }
}

/// Progress details for a model download: completion fraction, bytes
/// received so far, and the total expected size when known.
class DownloadProgress {
  const DownloadProgress({
    required this.fraction,
    required this.bytesReceived,
    this.totalBytes,
  });

  /// Completion fraction in the range `[0, 1]`.
  final double fraction;

  /// Number of payload bytes received so far.
  final int bytesReceived;

  /// Total expected payload size in bytes, or null when unknown.
  final int? totalBytes;
}

/// Callback type invoked for every download progress update.
typedef OnDownloadProgress = void Function(DownloadProgress progress);

/// Download a model with progress.
/// Returns the saved file path / OPFS name, or null if cancelled/failed.
Future<String?> downloadModel({
  required GemmaModel model,
  required String downloadUrl,
  required OnDownloadProgress? onProgress,
  CancelToken? cancelToken,
  String? hfToken,
}) async {
  final service = LocalModelService.instance;
  await service.initialize();

  final fileName = 'gemma-${model.name}.gguf';
  try {
    final request = http.Request('GET', Uri.parse(downloadUrl));
    final token = hfToken?.trim();
    if (token != null && token.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $token';
    }
    final response = await request.send();
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw Exception(
        'Authorization required (HTTP ${response.statusCode}). '
        'Open the model page on Hugging Face, sign in, accept the license, then either '
        'enter a Hugging Face access token and retry download, or download the .gguf in your browser and use Import from file.',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Download failed (HTTP ${response.statusCode})');
    }

    final total = response.contentLength ?? 0;
    var received = 0;

    // Stream chunks straight to storage as they arrive. Buffering the whole
    // (multi-GB) model and handing it to a single write() blows past the
    // browser's supported ArrayBuffer range and can exhaust memory.
    final StorageWriter writer;
    final String savedPath;
    if (kIsWeb) {
      writer = await openOpfsWriter(fileName);
      savedPath = fileName;
    } else {
      final dir = Directory(service.downloadDir);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      savedPath = '${service.downloadDir}/$fileName';
      writer = _FileStorageWriter(File(savedPath));
    }

    try {
      await for (final chunk in response.stream) {
        if (cancelToken?.isCancelled == true) {
          await writer.discard();
          return null;
        }
        await writer.write(
          chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
        );
        received += chunk.length;
        onProgress?.call(
          DownloadProgress(
            fraction: total > 0 ? (received / total).clamp(0.0, 1.0) : 1.0,
            bytesReceived: received,
            totalBytes: total > 0 ? total : null,
          ),
        );
      }
      await writer.close();
    } catch (e) {
      await writer.discard();
      rethrow;
    }

    onProgress?.call(
      DownloadProgress(
        fraction: 1.0,
        bytesReceived: received,
        totalBytes: received,
      ),
    );
    return savedPath;
  } catch (e) {
    if (cancelToken?.isCancelled == true) return null;
    rethrow;
  }
}

/// [StorageWriter] backed by a local file, mirroring the OPFS writer's
/// chunked, abort-safe semantics on native platforms.
class _FileStorageWriter implements StorageWriter {
  _FileStorageWriter(this._file);

  final File _file;
  IOSink? _sink;

  @override
  Future<void> write(Uint8List bytes) async {
    final sink = _sink ??= _file.openWrite(mode: FileMode.write);
    sink.add(bytes);
    // Flush per chunk so memory stays bounded and progress reflects bytes
    // actually on disk.
    await sink.flush();
  }

  @override
  Future<void> close() async {
    final sink = _sink;
    _sink = null;
    if (sink == null) return;
    await sink.flush();
    await sink.close();
  }

  @override
  Future<void> discard() async {
    final sink = _sink;
    _sink = null;
    if (sink != null) {
      try {
        await sink.close();
      } catch (_) {}
    }
    try {
      if (await _file.exists()) await _file.delete();
    } catch (_) {}
  }
}

/// Import a model file from device storage via file picker.
/// Returns the saved path / OPFS name, or null if cancelled.
Future<String?> importModelFromFile() async {
  final files = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['gguf', 'bin', 'task'],
  );
  if (files.isEmpty) return null;

  final picked = files.single;
  final service = LocalModelService.instance;
  await service.initialize();
  final safeName =
      (picked.name.isNotEmpty ? picked.name : 'imported-model.gguf').replaceAll(
        RegExp(r'[^a-zA-Z0-9._-]'),
        '_',
      );

  if (kIsWeb) {
    final writer = await openOpfsWriter(safeName);
    try {
      await for (final chunk in picked.readAsByteStream()) {
        await writer.write(chunk);
      }
      await writer.close();
    } catch (_) {
      await writer.discard();
      rethrow;
    }
    return safeName;
  }

  final srcPath = picked.path;
  if (srcPath == null) return null;
  final dir = Directory(service.downloadDir);
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  final destPath = '${service.downloadDir}/$safeName';
  await File(srcPath).copy(destPath);
  return destPath;
}

// ============================================================
// Generation & JSON Reliability
// ============================================================

/// Generate text using the loaded local model.
Future<String> _generateText({
  required GemmaModel model,
  required String prompt,
  OnTokenCallback? onTokenCallback,
  void Function(String text)? onComplete,
  CancelToken? cancel,
  Duration timeout = const Duration(seconds: 90),
  double temperature = 0.8,
  int maxTokens = 512,
  List<String> stopSequences = const [],
}) async {
  if (cancel?.isCancelled ?? false) {
    throw const LocalGenerationException('Generation cancelled');
  }

  final modelInstance = await LocalModelService().loadModel(model);
  if (modelInstance == null) {
    throw const LocalGenerationException(
      'Local model not available. Is it installed?',
    );
  }

  final result = await _withTimeout(
    _doGenerate(
      modelInstance,
      prompt,
      temperature: temperature,
      maxTokens: maxTokens,
      stopSequences: stopSequences,
      cancel: cancel,
    ),
    timeout: timeout,
  );
  // Ensure result is valid JSON; repair if needed.
  try {
    jsonDecode(result);
  } catch (_) {
    // Wrap plain text in a JSON envelope.
    return jsonEncode({'text': result});
  }
  onComplete?.call(result);
  return result;
}

/// Callback type for streaming tokens.
// typedef OnTokenCallback = void Function(String token); // moved above class

/// Execute the generation with timeout protection.
Future<String> _withTimeout(
  Future<String> future, {
  required Duration timeout,
}) async {
  try {
    return await future.timeout(timeout);
  } on TimeoutException {
    throw LocalGenerationException(
      'Generation timed out after ${timeout.inSeconds} seconds',
    );
  }
}

/// Core generation logic using the on-device runtime.
Future<String> _doGenerate(
  LocalGemmaModel modelInstance,
  String prompt, {
  double temperature = 0.8,
  int maxTokens = 512,
  List<String> stopSequences = const [],
  CancelToken? cancel,
}) async {
  // Use the flutter_llama runtime with the downloaded model file.
  return runLocalLlamaCompletion(
    modelPath: modelInstance.path,
    prompt: prompt,
    temperature: temperature,
    maxTokens: maxTokens,
    stopSequences: stopSequences,
    cancel: cancel,
  );
}
