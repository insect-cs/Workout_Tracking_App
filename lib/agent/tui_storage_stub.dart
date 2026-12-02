/// Web/no-filesystem fallback. Execution logs are persisted in the separate
/// TUI Hive box; temporary files are tracked in memory only.
class TuiStorageService {
  TuiStorageService();

  static const String executionLogsDirName = 'execution_logs';
  static const String tempDirName = 'temp';
  static const String cacheDirName = 'cache';
  static const String downloadsDirName = 'downloads';

  final Set<String> _active = <String>{};
  final Map<String, String> _memoryCache = <String, String>{};

  bool get isAvailable => false;
  String get rootPath => '';
  String get executionLogsDir => '';
  String get tempDir => '';
  String get cacheDir => '';
  String get downloadsDir => '';
  Set<String> get activeExecutions => Set.unmodifiable(_active);

  Future<void> ensureInitialized() async {}

  void registerActive(String executionId) => _active.add(executionId);

  void unregisterActive(String executionId) => _active.remove(executionId);

  bool isActive(String executionId) => _active.contains(executionId);

  Future<dynamic> tempForExecution(String executionId) async {
    registerActive(executionId);
    return null;
  }

  Future<void> cleanupExecutionTemp(String executionId) async {
    if (_active.contains(executionId)) return;
  }

  Future<void> writeCached(String key, String contents) async {
    _memoryCache[key] = contents;
  }

  Future<String?> readCached(String key) async => _memoryCache[key];

  Future<void> writeLog(String id, String json) async {}

  Future<void> removeLog(String id) async {}

  Future<List<String>> readLogs() async => const <String>[];

  Future<int> storageBytes() async => 0;

  Future<void> clearTuiMemory() async {
    _active.clear();
    _memoryCache.clear();
  }
}
