import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';

import '../ai/ai_mode.dart';
import 'agent_tool.dart';
import 'tool_source.dart';
import 'tui_storage.dart';
import 'tui_storage_usage.dart';

/// Lifecycle of a single tool execution.
enum TuiExecutionStatus { pending, running, completed, failed, cancelled }

/// Ordered stages shown in the terminal-style execution panel.
///
/// Internet tools use the full pipeline; local tools use only
/// [executingLocalTool] and a terminal stage.
enum TuiStage {
  queued,
  checkingConnectivity,
  identifyingInformation,
  selectingApprovedSource,
  sendingRequest,
  retrievingInformation,
  validatingSourceAndResponse,
  passingEvidenceToModel,
  generatingFinalResponse,
  executingLocalTool,
  completed,
  failed,
  cancelled,
}

extension TuiStageLabel on TuiStage {
  String get label => switch (this) {
    TuiStage.queued => 'Queued',
    TuiStage.checkingConnectivity => 'Checking internet connectivity',
    TuiStage.identifyingInformation => 'Identifying required information',
    TuiStage.selectingApprovedSource => 'Selecting an approved external source',
    TuiStage.sendingRequest => 'Sending request',
    TuiStage.retrievingInformation => 'Retrieving external information',
    TuiStage.validatingSourceAndResponse => 'Validating source and response',
    TuiStage.passingEvidenceToModel => 'Passing retrieved evidence to model',
    TuiStage.generatingFinalResponse => 'Generating final response',
    TuiStage.executingLocalTool => 'Executing local tool',
    TuiStage.completed => 'Completed',
    TuiStage.failed => 'Failed',
    TuiStage.cancelled => 'Cancelled',
  };
}

extension TuiStatusLabel on TuiExecutionStatus {
  String get label => switch (this) {
    TuiExecutionStatus.pending => 'Pending',
    TuiExecutionStatus.running => 'Running',
    TuiExecutionStatus.completed => 'Completed',
    TuiExecutionStatus.failed => 'Failed',
    TuiExecutionStatus.cancelled => 'Cancelled',
  };
}

/// One timestamped line in the execution log.
class TuiStageEvent {
  const TuiStageEvent({
    required this.stage,
    required this.at,
    this.detail = '',
  });

  final TuiStage stage;
  final DateTime at;
  final String detail;

  Map<String, dynamic> toJson() => {
    'stage': stage.name,
    'at': at.toIso8601String(),
    'detail': detail,
  };

  factory TuiStageEvent.fromJson(Map<String, dynamic> json) => TuiStageEvent(
    stage: TuiStage.values.firstWhere(
      (value) => value.name == json['stage'],
      orElse: () => TuiStage.queued,
    ),
    at: DateTime.tryParse(json['at'] as String? ?? '') ?? DateTime.now(),
    detail: (json['detail'] as String?) ?? '',
  );
}

/// Immutable snapshot of one tool execution.
class TuiExecutionRecord {
  const TuiExecutionRecord({
    required this.id,
    required this.tool,
    required this.description,
    required this.category,
    required this.mode,
    required this.online,
    required this.requestSummary,
    required this.target,
    required this.status,
    required this.startedAt,
    this.stages = const <TuiStageEvent>[],
    this.sources = const <SourceAttribution>[],
    this.verification = 'not_checked',
    this.resultSummary = '',
    this.errorCode,
    this.finishedAt,
  });

  final String id;
  final String tool;
  final String description;
  final ToolCategory category;
  final AiMode mode;
  final bool online;
  final String requestSummary;

  /// Approved domain/endpoint, never a full URL with a token in it.
  final String target;
  final TuiExecutionStatus status;
  final DateTime startedAt;
  final DateTime? finishedAt;
  final List<TuiStageEvent> stages;
  final List<SourceAttribution> sources;

  /// `local_source`, `verified`, `unverified`, `unavailable` or `not_checked`.
  final String verification;
  final String resultSummary;
  final String? errorCode;

  bool get isInternet => category == ToolCategory.internet;
  bool get isActive =>
      status == TuiExecutionStatus.pending ||
      status == TuiExecutionStatus.running;

  Duration? get duration => finishedAt?.difference(startedAt);

  String get statusLabel => status.label;

  TuiExecutionRecord copyWith({
    TuiExecutionStatus? status,
    DateTime? finishedAt,
    List<TuiStageEvent>? stages,
    List<SourceAttribution>? sources,
    String? verification,
    String? resultSummary,
    String? errorCode,
    bool? online,
    String? target,
  }) => TuiExecutionRecord(
    id: id,
    tool: tool,
    description: description,
    category: category,
    mode: mode,
    online: online ?? this.online,
    requestSummary: requestSummary,
    target: target ?? this.target,
    status: status ?? this.status,
    startedAt: startedAt,
    finishedAt: finishedAt ?? this.finishedAt,
    stages: stages ?? this.stages,
    sources: sources ?? this.sources,
    verification: verification ?? this.verification,
    resultSummary: resultSummary ?? this.resultSummary,
    errorCode: errorCode,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'tool': tool,
    'description': description,
    'category': category.name,
    'mode': mode.name,
    'online': online,
    'requestSummary': requestSummary,
    'target': target,
    'status': status.name,
    'startedAt': startedAt.toIso8601String(),
    if (finishedAt != null) 'finishedAt': finishedAt!.toIso8601String(),
    'stages': stages.map((stage) => stage.toJson()).toList(),
    'sources': sources.map((source) => source.toJson()).toList(),
    'verification': verification,
    'resultSummary': resultSummary,
    if (errorCode != null) 'errorCode': errorCode,
  };

  factory TuiExecutionRecord.fromJson(Map<String, dynamic> json) =>
      TuiExecutionRecord(
        id: (json['id'] as String?) ?? '',
        tool: (json['tool'] as String?) ?? 'unknown',
        description: (json['description'] as String?) ?? '',
        category: json['category'] == 'internet'
            ? ToolCategory.internet
            : ToolCategory.local,
        mode: json['mode'] == 'local' ? AiMode.local : AiMode.api,
        online: json['online'] as bool? ?? false,
        requestSummary: (json['requestSummary'] as String?) ?? '',
        target: (json['target'] as String?) ?? '',
        status: TuiExecutionStatus.values.firstWhere(
          (value) => value.name == json['status'],
          orElse: () => TuiExecutionStatus.completed,
        ),
        startedAt:
            DateTime.tryParse(json['startedAt'] as String? ?? '') ??
            DateTime.now(),
        finishedAt: DateTime.tryParse(json['finishedAt'] as String? ?? ''),
        stages: (json['stages'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map(
              (stage) =>
                  TuiStageEvent.fromJson(Map<String, dynamic>.from(stage)),
            )
            .toList(),
        sources: SourceAttribution.decodeList(json['sources']),
        verification: (json['verification'] as String?) ?? 'not_checked',
        resultSummary: (json['resultSummary'] as String?) ?? '',
        errorCode: json['errorCode'] as String?,
      );
}

/// Manual Hive adapter (typeId 43, the next free id after KB=41 and chat=42).
class TuiExecutionRecordAdapter extends TypeAdapter<TuiExecutionRecord> {
  @override
  final int typeId = 43;

  @override
  TuiExecutionRecord read(BinaryReader reader) {
    final decoded = jsonDecode(reader.readString());
    return TuiExecutionRecord.fromJson(
      decoded is Map<String, dynamic>
          ? decoded
          : Map<String, dynamic>.from(decoded as Map),
    );
  }

  @override
  void write(BinaryWriter writer, TuiExecutionRecord obj) {
    writer.writeString(jsonEncode(obj.toJson()));
  }
}

/// Reactive, device-local monitor for live tool execution.
///
/// Every call gets its own immutable record keyed by a unique id, so parallel
/// tool calls can never overwrite each other. UI listens with
/// `addListener`/`AnimatedBuilder`; [stream] is provided for stream-based
/// consumers. Only sanitized metadata is ever recorded.
class TuiExecutionMonitor extends ChangeNotifier {
  TuiExecutionMonitor._();

  static final TuiExecutionMonitor instance = TuiExecutionMonitor._();

  static const String boxName = 'tui_executions';
  static const int maxRecords = 200;

  /// Dedicated application-private TUI storage (logs/temp/cache/downloads).
  final TuiStorageService storage = TuiStorageService();

  /// Configurable execution-log retention. [maxRecords] is the default count.
  int retentionCount = maxRecords;

  /// Optional age-based retention. Records older than this are pruned.
  Duration? retentionAge;

  final List<TuiExecutionRecord> _records = <TuiExecutionRecord>[];
  final StreamController<TuiExecutionRecord> _events =
      StreamController<TuiExecutionRecord>.broadcast();

  Box<TuiExecutionRecord>? _box;
  bool _loaded = false;
  bool _testMode = false;
  int _sequence = 0;
  final Set<String> _cancelled = <String>{};

  Stream<TuiExecutionRecord> get stream => _events.stream;

  bool get isLoaded => _loaded;

  List<TuiExecutionRecord> get records => List.unmodifiable(_records);

  List<TuiExecutionRecord> get activeRecords =>
      _records.where((record) => record.isActive).toList();

  TuiExecutionRecord? latestFor(String tool) {
    for (final record in _records) {
      if (record.tool == tool) return record;
    }
    return null;
  }

  TuiExecutionRecord? byId(String id) {
    for (final record in _records) {
      if (record.id == id) return record;
    }
    return null;
  }

  bool isCancelled(String id) => _cancelled.contains(id);

  int countByStatus(TuiExecutionStatus status) =>
      _records.where((record) => record.status == status).length;

  int get totalExecutions => _records.length;

  int get internetExecutions =>
      _records.where((record) => record.isInternet).length;

  /// Average duration of completed/failed/cancelled executions.
  Duration get averageDuration {
    final durations = _records
        .where((record) => record.duration != null)
        .map((record) => record.duration!)
        .toList();
    if (durations.isEmpty) return Duration.zero;
    final micros = durations.fold<int>(
      0,
      (total, duration) => total + duration.inMicroseconds,
    );
    return Duration(microseconds: micros ~/ durations.length);
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    if (_testMode) return;
    try {
      await storage.ensureInitialized();
      if (!Hive.isAdapterRegistered(TuiExecutionRecordAdapter().typeId)) {
        Hive.registerAdapter(TuiExecutionRecordAdapter());
      }
      _box = await Hive.openBox<TuiExecutionRecord>(boxName);
      final stored = _box!.values.toList()
        ..sort((a, b) => b.startedAt.compareTo(a.startedAt));
      _records
        ..clear()
        ..addAll(stored.take(retentionCount));
    } catch (error) {
      debugPrint('TUI execution box unavailable, using memory only: $error');
      try {
        await Hive.deleteBoxFromDisk(boxName);
        _box = await Hive.openBox<TuiExecutionRecord>(boxName);
      } catch (_) {
        _box = null;
      }
    }
    recoverInterrupted();
  }

  /// On restart, executions left pending/running are marked cancelled
  /// ("interrupted") and their temporary files are cleaned. Public for tests.
  void recoverInterrupted() {
    for (var index = 0; index < _records.length; index++) {
      final record = _records[index];
      if (!record.isActive) continue;
      _records[index] = record.copyWith(
        status: TuiExecutionStatus.cancelled,
        finishedAt: DateTime.now(),
        resultSummary: 'Interrupted: execution did not finish before app '
            'restart. No partial evidence was used.',
        errorCode: 'interrupted',
        verification: 'unavailable',
        stages: [
          ...record.stages,
          TuiStageEvent(stage: TuiStage.cancelled, at: DateTime.now()),
        ],
      );
      persist(_records[index]);
      unawaited(storage.cleanupExecutionTemp(record.id));
      storage.unregisterActive(record.id);
    }
  }

  /// Applies retention policy (count + age) and prunes.
  void applyRetention() {
    if (retentionAge != null) {
      final cutoff = DateTime.now().subtract(retentionAge!);
      _records.removeWhere((record) => record.startedAt.isBefore(cutoff));
    }
    if (_records.length > retentionCount) {
      final removed = _records.sublist(retentionCount);
      _records.removeRange(retentionCount, _records.length);
      for (final record in removed) {
        unawaited(_box?.delete(record.id));
        unawaited(storage.removeLog(record.id));
      }
    }
  }

  String newId() =>
      'exec-${DateTime.now().microsecondsSinceEpoch}-${_sequence++}';

  /// Creates a pending record. Callers update *this* id only.
  TuiExecutionRecord begin({
    required String name,
    required String description,
    required ToolCategory category,
    required AiMode mode,
    required bool online,
    required String requestSummary,
    String target = '',
    String? id,
  }) {
    final record = TuiExecutionRecord(
      id: id ?? newId(),
      tool: name,
      description: description,
      category: category,
      mode: mode,
      online: online,
      requestSummary: sanitize(requestSummary),
      target: sanitize(target),
      status: TuiExecutionStatus.pending,
      startedAt: DateTime.now(),
      stages: [
        TuiStageEvent(stage: TuiStage.queued, at: DateTime.now()),
      ],
      verification: 'not_checked',
    );
    _records.insert(0, record);
    _publish(record);
    _trim();
    return record;
  }

  /// Records the connectivity result for one execution.
  void setConnectivity(String id, bool online) =>
      _update(id, (record) => record.copyWith(online: online));

  /// Appends a stage to one execution and moves pending → running.
  void stage(
    String id,
    TuiStage stage, {
    String detail = '',
  }) {
    _update(id, (record) {
      final stages = <TuiStageEvent>[
        ...record.stages,
        TuiStageEvent(
          stage: stage,
          at: DateTime.now(),
          detail: sanitize(detail),
        ),
      ];
      return record.copyWith(
        status: record.status == TuiExecutionStatus.pending
            ? TuiExecutionStatus.running
            : record.status,
        stages: stages,
      );
    });
  }

  void complete(
    String id, {
    required String resultSummary,
    required List<SourceAttribution> sources,
    required String verification,
    String? target,
  }) {
    storage.unregisterActive(id);
    unawaited(storage.cleanupExecutionTemp(id));
    _update(id, (record) {
      if (!record.isActive) return record;
      return record.copyWith(
        status: TuiExecutionStatus.completed,
        finishedAt: DateTime.now(),
        resultSummary: sanitize(resultSummary),
        sources: sources,
        verification: verification,
        target: (target == null || target.isEmpty) ? record.target : sanitize(target),
        stages: [
          ...record.stages,
          TuiStageEvent(stage: TuiStage.completed, at: DateTime.now()),
        ],
      );
    });
  }

  void fail(
    String id, {
    required String reason,
    String? errorCode,
    String verification = 'unavailable',
  }) {
    storage.unregisterActive(id);
    unawaited(storage.cleanupExecutionTemp(id));
    _update(id, (record) {
      if (!record.isActive) return record;
      return record.copyWith(
        status: TuiExecutionStatus.failed,
        finishedAt: DateTime.now(),
        resultSummary: sanitize(reason),
        errorCode: errorCode,
        verification: verification,
        stages: [
          ...record.stages,
          TuiStageEvent(
            stage: TuiStage.failed,
            at: DateTime.now(),
            detail: sanitize(errorCode ?? ''),
          ),
        ],
      );
    });
  }

  void cancel(String id) {
    _cancelled.add(id);
    storage.unregisterActive(id);
    unawaited(storage.cleanupExecutionTemp(id));
    _update(id, (record) {
      if (!record.isActive) return record;
      return record.copyWith(
        status: TuiExecutionStatus.cancelled,
        finishedAt: DateTime.now(),
        resultSummary: 'Cancelled by user. No further evidence was used.',
        verification: 'unavailable',
        stages: [
          ...record.stages,
          TuiStageEvent(stage: TuiStage.cancelled, at: DateTime.now()),
        ],
      );
    });
  }

  void cancelAllActive() {
    for (final record in activeRecords) {
      cancel(record.id);
    }
  }

  void disposeStream() {
    if (!_events.isClosed) _events.close();
  }

  /// Actual on-disk bytes used by the TUI Hive box (0 on web/memory-only).
  Future<int> storageBytes() async {
    var total = await storage.storageBytes();
    final path = _box?.path;
    if (path != null && path.isNotEmpty) {
      total += await tuiStorageBytes(path);
    }
    return total;
  }

  Future<void> clear() async {
    cancelAllActive();
    _records.clear();
    _cancelled.clear();
    if (_testMode) {
      notifyListeners();
      return;
    }
    try {
      await _box?.clear();
      await _box?.flush();
    } catch (_) {
      // Memory was cleared even when the box is unavailable.
    }
    // Clears TUI logs, temp outputs, cached responses and temp downloads only.
    // Never touches app data, GGUF models, RAG, secure storage or tool config.
    await storage.clearTuiMemory();
    notifyListeners();
  }

  /// Test-only: isolates the monitor from Hive and starts with an empty log.
  Future<void> resetForTesting() async {
    _testMode = true;
    _loaded = true;
    _records.clear();
    _cancelled.clear();
    _sequence = 0;
    final box = _box;
    _box = null;
    if (box != null && box.isOpen) {
      try {
        await box.close();
      } catch (_) {}
    }
    notifyListeners();
  }

  void _update(
    String id,
    TuiExecutionRecord Function(TuiExecutionRecord record) mutate,
  ) {
    final index = _records.indexWhere((record) => record.id == id);
    if (index < 0) return;
    final updated = mutate(_records[index]);
    if (identical(updated, _records[index])) return;
    // Replace only this id — parallel executions keep their own state.
    _records[index] = updated;
    _publish(updated);
  }

  void _publish(TuiExecutionRecord record) {
    if (!_events.isClosed) _events.add(record);
    persist(record);
    notifyListeners();
  }

  void _trim() {
    if (_records.length <= retentionCount) return;
    final removed = _records.sublist(retentionCount);
    _records.removeRange(retentionCount, _records.length);
    for (final record in removed) {
      unawaited(_box?.delete(record.id));
      unawaited(storage.removeLog(record.id));
    }
    unawaited(_persistAll());
  }

  Future<void> _persistAll() async {
    final box = _box;
    if (box == null || _testMode) return;
    try {
      await box.putAll({
        for (final record in _records) record.id: record,
      });
    } catch (_) {}
  }

  void persist(TuiExecutionRecord record) {
    if (_testMode) return;
    if (_box != null) unawaited(_box!.put(record.id, record));
    unawaited(storage.writeLog(record.id, jsonEncode(record.toJson())));
  }

  /// Builds a short, credential-free description of the model's arguments.
  static String buildRequestSummary(Map<String, dynamic> args) {
    final sensitive = RegExp(
      r'(key|token|secret|password|auth|credential|header|authorization)',
      caseSensitive: false,
    );
    final parts = <String>[];
    for (final entry in args.entries) {
      if (sensitive.hasMatch(entry.key)) {
        parts.add('${entry.key}=[redacted]');
        continue;
      }
      final value = entry.value;
      if (value is Map || value is List) {
        parts.add('${entry.key}=[${_count(value)} items]');
      } else if (value is String) {
        parts.add('${entry.key}="${sanitize(value)}"');
      } else {
        parts.add('${entry.key}=$value');
      }
      if (parts.length >= 6) break;
    }
    return sanitize(parts.join(', '));
  }

  /// Removes tokens, credentials and URL queries from any displayed text.
  static String sanitize(String text) {
    var result = text.trim();
    if (result.isEmpty) return '';
    result = result.replaceAllMapped(
      RegExp(r'\bbearer\s+\S+', caseSensitive: false),
      (match) => '${match.group(0)!.split(RegExp(r'\s+')).first} [redacted]',
    );
    result = result.replaceAllMapped(
      RegExp(
        r'((api[_-]?key|access[_-]?token|token|secret|password|credential|authorization)["\s:=]+)[^\s,;}\]]+',
        caseSensitive: false,
      ),
      (match) => '${match.group(1)}[redacted]',
    );
    result = result.replaceAllMapped(
      RegExp(r'https?://[^\s,;)\]]+'),
      (match) {
        final uri = Uri.tryParse(match.group(0)!);
        if (uri == null) return '[url]';
        return '${uri.scheme}://${uri.host}${uri.path}';
      },
    );
    return _clip(result, 240);
  }

  /// Maps a tool name to the approved domain/endpoint it may contact.
  static String targetFor(String tool, Map<String, dynamic> args) {
    switch (tool) {
      case 'web_search':
        return 'html.duckduckgo.com';
      case 'nutrition_lookup':
        return 'world.openfoodfacts.org';
      case 'exercise_lookup':
        return 'en.wikipedia.org';
      case 'research_lookup':
        return 'eutils.ncbi.nlm.nih.gov';
      case 'compare_sources':
        return 'multiple approved sources';
      case 'external_rest_api':
        final id = args['endpoint']?.toString().trim() ?? '';
        return id.isEmpty ? 'approved REST endpoint' : 'approved:$id';
      default:
        return '';
    }
  }

  static int _count(Object value) =>
      value is Map ? value.length : (value is List ? value.length : 0);

  static String _clip(String text, int max) =>
      text.length <= max ? text : '${text.substring(0, max - 1)}…';
}
