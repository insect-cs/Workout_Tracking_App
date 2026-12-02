import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class TuiStorageService {
  // ignore: prefer_initializing_formals
  TuiStorageService({Directory? baseDir}) : _baseDir = baseDir;

  final Directory? _baseDir;

  static const String _rootName = 'tui';
  static const String executionLogsDirName = 'execution_logs';
  static const String tempDirName = 'temp';
  static const String cacheDirName = 'cache';
  static const String downloadsDirName = 'downloads';

  Directory? _root;
  Directory? _logs;
  Directory? _temp;
  Directory? _cache;
  Directory? _downloads;
  final Set<String> _active = <String>{};

  bool _initialized = false;

  bool get isAvailable => true;
  String get rootPath => _root?.path ?? '';
  String get executionLogsDir => _logs?.path ?? '';
  String get tempDir => _temp?.path ?? '';
  String get cacheDir => _cache?.path ?? '';
  String get downloadsDir => _downloads?.path ?? '';

  Set<String> get activeExecutions => Set.unmodifiable(_active);

  Future<void> ensureInitialized() async {
    if (_initialized) return;
    Directory base;
    try {
      base = _baseDir ?? await getApplicationSupportDirectory();
    } catch (_) {
      // In test/headless contexts the plugin is unavailable; fall back to a
      // system temp base. Production always uses app-private storage.
      base = _baseDir ?? Directory.systemTemp;
    }
    _root = Directory('${base.path}${Platform.pathSeparator}$_rootName');
    _logs = Directory('${_root!.path}${Platform.pathSeparator}$executionLogsDirName');
    _temp = Directory('${_root!.path}${Platform.pathSeparator}$tempDirName');
    _cache = Directory('${_root!.path}${Platform.pathSeparator}$cacheDirName');
    _downloads =
        Directory('${_root!.path}${Platform.pathSeparator}$downloadsDirName');
    for (final dir in [_root!, _logs!, _temp!, _cache!, _downloads!]) {
      if (!dir.existsSync()) dir.createSync(recursive: true);
    }
    _initialized = true;
  }

  // ------------------------------------------------------------------
  // Active execution tracking — temp files are not cleaned while in use.
  // ------------------------------------------------------------------

  void registerActive(String executionId) => _active.add(executionId);

  void unregisterActive(String executionId) => _active.remove(executionId);

  bool isActive(String executionId) => _active.contains(executionId);

  // ------------------------------------------------------------------
  // Temporary files per execution.
  // ------------------------------------------------------------------

  Future<Directory> tempForExecution(String executionId) async {
    await ensureInitialized();
    final safe = _safeName(executionId);
    final dir = Directory('${_temp!.path}${Platform.pathSeparator}$safe');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    registerActive(executionId);
    return dir;
  }

  Future<void> cleanupExecutionTemp(String executionId) async {
    await ensureInitialized();
    final safe = _safeName(executionId);
    final dir = Directory('${_temp!.path}${Platform.pathSeparator}$safe');
    // Never delete temporary files for an execution that is still active.
    if (_active.contains(executionId)) return;
    if (dir.existsSync()) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
  }

  // ------------------------------------------------------------------
  // Cached external responses.
  // ------------------------------------------------------------------

  Future<void> writeCached(String key, String contents) async {
    await ensureInitialized();
    final file = File('${_cache!.path}${Platform.pathSeparator}${_safeName(key)}');
    await file.writeAsString(contents);
  }

  Future<String?> readCached(String key) async {
    await ensureInitialized();
    final file = File('${_cache!.path}${Platform.pathSeparator}${_safeName(key)}');
    if (!file.existsSync()) return null;
    try {
      return await file.readAsString();
    } catch (_) {
      return null;
    }
  }

  // ------------------------------------------------------------------
  // Execution logs.
  // ------------------------------------------------------------------

  Future<void> writeLog(String id, String json) async {
    await ensureInitialized();
    final file = File(
      '${_logs!.path}${Platform.pathSeparator}${_safeName(id)}.json',
    );
    await file.writeAsString(json);
  }

  Future<void> removeLog(String id) async {
    await ensureInitialized();
    final file = File(
      '${_logs!.path}${Platform.pathSeparator}${_safeName(id)}.json',
    );
    if (file.existsSync()) await file.delete();
  }

  Future<List<String>> readLogs() async {
    await ensureInitialized();
    final dir = _logs!;
    if (!dir.existsSync()) return const <String>[];
    final result = <String>[];
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.endsWith('.json')) {
        try {
          result.add(await entity.readAsString());
        } catch (_) {}
      }
    }
    return result;
  }

  // ------------------------------------------------------------------
  // Usage.
  // ------------------------------------------------------------------

  Future<int> storageBytes() async {
    await ensureInitialized();
    return _directoryBytes(_root!);
  }

  int _directoryBytes(Directory dir) {
    if (!dir.existsSync()) return 0;
    var total = 0;
    try {
      for (final entity in dir.listSync(recursive: true)) {
        if (entity is File) total += entity.lengthSync();
      }
    } catch (_) {}
    return total;
  }

  // ------------------------------------------------------------------
  // Clear TUI memory. Only touches `tui/`. Never touches app data outside it.
  // ------------------------------------------------------------------

  Future<void> clearTuiMemory() async {
    await ensureInitialized();
    // Clear logs, cache and downloads. Clear temp but NEVER delete files for
    // an execution that is currently active.
    await _clearDirectoryContents(_logs!);
    await _clearDirectoryContents(_cache!);
    await _clearDirectoryContents(_downloads!);
    await _clearInactiveTemp(_temp!);
  }

  Future<void> _clearInactiveTemp(Directory dir) async {
    if (!dir.existsSync()) return;
    try {
      await for (final entity in dir.list()) {
        final name = _baseName(entity.path);
        if (_active.contains(name) ||
            _active.any((id) => _safeName(id) == name)) {
          continue; // execution in progress — do not delete its temp files
        }
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<void> _clearDirectoryContents(Directory dir) async {
    if (!dir.existsSync()) return;
    try {
      await for (final entity in dir.list()) {
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  static String _baseName(String path) {
    final parts = path.split(Platform.pathSeparator);
    for (var index = parts.length - 1; index >= 0; index--) {
      if (parts[index].isNotEmpty) return parts[index];
    }
    return '';
  }

  static String _safeName(String value) {
    final cleaned = value.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return cleaned.isEmpty ? 'unnamed' : cleaned;
  }
}
