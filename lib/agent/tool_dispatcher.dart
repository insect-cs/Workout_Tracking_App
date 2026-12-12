import '../ai/ai_mode.dart';
import 'agent_tool.dart';
import 'tool_network.dart';
import 'source_verification.dart';
import 'tool_source.dart';
import 'tui_execution.dart';

/// Execution context supplied by the agent for every tool call.
class ToolContext {
  ToolContext({
    required this.mode,
    required this.connectivityCheck,
    required this.http,
    DateTime Function()? now,
    this.allowInternet = true,
    this.monitor,
  }) : now = now ?? DateTime.now;

  AiMode mode;
  final Future<bool> Function() connectivityCheck;
  final ToolHttpClient http;
  final DateTime Function() now;

  /// Live execution monitor. Optional so older call sites and tests keep
  /// working unchanged; the agent supplies the shared singleton.
  final TuiExecutionMonitor? monitor;

  /// True unless the user/app has disabled internet tools entirely.
  bool allowInternet;

  /// Both modes can request any registered tool. Mode additionally controls
  /// fallbacks: API mode never substitutes a local source for a failed
  /// external lookup, while local mode may fall back to on-device tools.
  void setMode(AiMode newMode) => mode = newMode;

  Future<bool> isOnline() async {
    try {
      return await connectivityCheck();
    } catch (_) {
      return false;
    }
  }
}

/// Structured, serializable result returned by the dispatcher.
class ToolResponse {
  const ToolResponse({
    required this.tool,
    required this.ok,
    required this.category,
    required this.mode,
    required this.message,
    required this.retrievedAt,
    this.data = const <String, dynamic>{},
    this.sources = const <SourceAttribution>[],
    this.errorCode,
    this.pendingAction,
    this.executionId = '',
  });

  final String tool;
  final bool ok;
  final ToolCategory category;
  final AiMode mode;
  final String message;
  final DateTime retrievedAt;
  final Map<String, dynamic> data;
  final List<SourceAttribution> sources;
  final String? errorCode;
  final PendingAction? pendingAction;

  /// Id of the matching TUI execution record (empty when unmonitored).
  final String executionId;

  ToolResponse copyWith({String? executionId}) => ToolResponse(
    tool: tool,
    ok: ok,
    category: category,
    mode: mode,
    message: message,
    retrievedAt: retrievedAt,
    data: data,
    sources: sources,
    errorCode: errorCode,
    pendingAction: pendingAction,
    executionId: executionId ?? this.executionId,
  );

  Map<String, dynamic> toJson() => {
        'toolResponse': true,
        'tool': tool,
        'executionId': executionId,
        'ok': ok,
        'category': category.name,
        'mode': mode.name,
        'message': message,
        'retrievedAt': retrievedAt.toIso8601String(),
        if (errorCode != null) 'errorCode': errorCode,
        'data': data,
        'sources': sources.map((source) => source.toJson()).toList(),
      };
}

/// Central registry + dispatcher for agent tools.
///
/// It is the single execution boundary between model output and app code:
///  - only registered tools can run (no scripts, no shell, no eval),
///  - arguments are validated,
///  - internet tools check connectivity and the domain allowlist,
///  - failures become structured errors with safe local fallbacks,
///  - every result carries attribution and a retrieval timestamp.
class ToolDispatcher extends ToolRegistry {
  ToolDispatcher({required super.tools, required this.context});

  final ToolContext context;

  void setMode(AiMode mode) => context.setMode(mode);

  @override
  Future<ToolResult> run(String name, Map<String, dynamic> args) async {
    final response = await runStructured(name, args);
    return ToolResult.fromStructured(
      ok: response.ok,
      message: response.message,
      data: response.toJson(),
      sources: response.sources,
      structured: response.data,
      errorCode: response.errorCode,
      pendingAction: response.pendingAction,
    );
  }

  /// Runs one tool with full structured metadata and live TUI telemetry.
  Future<ToolResponse> runStructured(
    String name,
    Map<String, dynamic> args,
  ) async {
    final retrievedAt = context.now();
    final monitor = context.monitor;
    final tool = find(name);
    final category = tool?.category ?? ToolCategory.local;
    final target = TuiExecutionMonitor.targetFor(name, args);

    final execution = monitor?.begin(
      name: name,
      description: tool?.description ?? 'Unregistered tool request',
      category: category,
      mode: context.mode,
      online: false,
      requestSummary: TuiExecutionMonitor.buildRequestSummary(args),
      target: target,
    );
    final executionId = execution?.id ?? '';
    if (executionId.isNotEmpty) {
      monitor!.storage.registerActive(executionId);

      monitor.stage(
        executionId,
        category == ToolCategory.internet
            ? TuiStage.checkingConnectivity
            : TuiStage.executingLocalTool,
        detail: target,
      );
    }

    // Every exit path goes through [respond] so the monitor always reaches a
    // terminal status, even for unsupported tools or invalid arguments.
    ToolResponse respond(ToolResponse response) {
      final finalResponse = response.copyWith(executionId: executionId);
      if (executionId.isEmpty) return finalResponse;
      if (finalResponse.ok) {
        final domains = finalResponse.sources.map((s) => s.domain).toSet()
          ..remove('local');
        monitor!.complete(
          executionId,
          resultSummary: finalResponse.message,
          sources: finalResponse.sources,
          verification: _verification(finalResponse, name, args),
          target: domains.isEmpty ? null : domains.join(', '),
        );
      } else {
        monitor!.fail(
          executionId,
          reason: finalResponse.message,
          errorCode: finalResponse.errorCode,
          verification: 'unavailable',
        );
      }
      return finalResponse;
    }

    ToolResponse error({required String code, required String reason}) => _error(
      tool: name,
      category: category,
      code: code,
      reason: reason,
      retrievedAt: retrievedAt,
    );

    if (tool == null) {
      return respond(
        error(
          code: 'unsupported_tool',
          reason: 'Unsupported tool "$name". Only registered tools can run.',
        ),
      );
    }

    if (!tool.allowedModes.contains(context.mode)) {
      return respond(
        error(
          code: 'mode_not_allowed',
          reason: 'Tool "$name" is not available in ${context.mode.name} mode.',
        ),
      );
    }

    final argumentError = validateArgs(tool, args);
    if (argumentError != null) {
      return respond(error(code: 'invalid_arguments', reason: argumentError));
    }

    var online = true;
    if (tool.requiresNetwork) {
      online = await context.isOnline();
      if (executionId.isNotEmpty) {
        monitor!.setConnectivity(executionId, online);
        monitor.stage(
          executionId,
          TuiStage.identifyingInformation,
          detail: target,
        );
      }
      if (!context.allowInternet) {
        final fallback = await _fallback(tool, args, retrievedAt);
        if (fallback != null) return respond(fallback);
        return respond(
          error(
            code: 'internet_disabled',
            reason: 'Internet tools are disabled. No external information was '
                'retrieved.',
          ),
        );
      }
      if (!online) {
        final fallback = await _fallback(tool, args, retrievedAt);
        if (fallback != null) return respond(fallback);
        return respond(
          error(
            code: 'offline',
            reason: 'Internet access is unavailable. No external information '
                'was retrieved; do not guess the answer.',
          ),
        );
      }
      if (executionId.isNotEmpty) {
        monitor!.stage(
          executionId,
          TuiStage.selectingApprovedSource,
          detail: target,
        );
      }
    }

    if (executionId.isNotEmpty && monitor!.isCancelled(executionId)) {
      return respond(
        error(code: 'cancelled', reason: 'Cancelled by user before execution.'),
      );
    }
    if (executionId.isNotEmpty) {
      monitor!.stage(
        executionId,
        tool.requiresNetwork
            ? TuiStage.sendingRequest
            : TuiStage.executingLocalTool,
        detail: target,
      );
    }

    try {
      final result = await tool.run(args);
      if (executionId.isNotEmpty && monitor!.isCancelled(executionId)) {
        return respond(
          error(code: 'cancelled', reason: 'Cancelled by user during execution.'),
        );
      }
      if (tool.requiresNetwork && executionId.isNotEmpty) {
        monitor!.stage(executionId, TuiStage.retrievingInformation);
        monitor.stage(executionId, TuiStage.validatingSourceAndResponse);
      }
      if (!result.ok && tool.requiresNetwork) {
        final fallback = await _fallback(tool, args, retrievedAt);
        if (fallback != null) return respond(fallback);
      }
      final response = ToolResponse(
        tool: name,
        ok: result.ok,
        category: tool.category,
        mode: context.mode,
        message: result.message,
        retrievedAt: retrievedAt,
        data: result.data ?? result.structured ?? const <String, dynamic>{},
        sources: result.sources,
        errorCode: result.errorCode,
        pendingAction: result.pendingAction,
      );
      if (tool.requiresNetwork && executionId.isNotEmpty) {
        monitor!.stage(executionId, TuiStage.passingEvidenceToModel);
      }
      return respond(response);
    } catch (caught) {
      final safe = _safeError(caught);
      if (tool.requiresNetwork) {
        final fallback = await _fallback(tool, args, retrievedAt);
        if (fallback != null) return respond(fallback);
      }
      return respond(
        error(
          code: tool.requiresNetwork ? 'source_unavailable' : 'tool_failed',
          reason: 'The tool could not complete: $safe',
        ),
      );
    }
  }

  /// Honest verification label derived only from data the tool actually
  /// returned. No source data means no verification claim.
  /// Honest verification label. A search result alone is NOT verification:
  /// `verified` requires structure + relevance + an approved, trusted source
  /// (and multiple independent sources for health claims).
  static String _verification(
    ToolResponse response,
    String toolName,
    Map<String, dynamic> args,
  ) {
    if (!response.ok) return 'unavailable';
    if (response.errorCode == 'offline_fallback') return 'local_source';
    if (response.category == ToolCategory.local) return 'local_source';
    if (response.sources.isEmpty) return 'unverified';
    final query = args['query']?.toString() ?? args['q']?.toString() ?? '';
    final healthClaim = SourceVerifier.isHealthClaim(query) ||
        SourceVerifier.isHealthTool(toolName);
    final verifier = SourceVerifier();
    return verifier
        .verify(
          query: query,
          sources: response.sources,
          healthClaim: healthClaim,
        )
        .status;
  }

  /// Follows a tool's declared fallback chain when it cannot return an answer.
  ///
  /// Chains may include another internet source (e.g. `usda_fdc_lookup` →
  /// `nutrition_lookup` → `rag_search`). Internet fallbacks only run while
  /// online and permitted; the final local fallback is always a knowledge-base
  /// search, never an invented external answer. Visited names prevent loops.
  Future<ToolResponse?> _fallback(
    AgentTool tool,
    Map<String, dynamic> args,
    DateTime retrievedAt,
  ) async {
    final rawQuery = args['query'] ?? args['q'] ?? args['term'];
    final query = rawQuery?.toString().trim() ?? '';
    if (query.isEmpty) return null;

    final apiMode = context.mode == AiMode.api;
    final visited = <String>{tool.name};
    var current = tool;
    while (true) {
      final name = current.fallbackTool;
      if (name == null || !visited.add(name)) return null;
      final fallback = find(name);
      if (fallback == null) return null;
      // API mode answers from external sources only. A failed internet tool
      // may retry another internet source, but never silently becomes a local
      // answer (get_day_log/rag_search/calculators). This keeps the TUI honest
      // instead of reporting "Internet source unavailable; used local tool".
      if (apiMode && !fallback.requiresNetwork) continue;

      if (fallback.requiresNetwork &&
          (!await context.isOnline() || !context.allowInternet)) {
        current = fallback;
        continue;
      }

      try {
        final result = await fallback.run({'query': query, 'k': 3});
        if (!result.ok) {
          current = fallback;
          continue;
        }
        final local = !fallback.requiresNetwork;
        return ToolResponse(
          tool: tool.name,
          ok: true,
          category: tool.category,
          mode: context.mode,
          message: local
              ? 'OK: Internet source unavailable; used local tool "$name": '
                  '${result.message.substring(4)}'
              : 'OK: Primary source unavailable; used fallback tool "$name": '
                  '${result.message.substring(4)}',
          retrievedAt: retrievedAt,
          data: {
            'fallbackTool': name,
            ...result.data ?? result.structured ?? const <String, dynamic>{},
          },
          sources: result.sources,
          errorCode: local ? 'offline_fallback' : null,
        );
      } catch (_) {
        current = fallback;
      }
    }
  }

  ToolResponse _error({
    required String tool,
    required ToolCategory category,
    required String code,
    required String reason,
    required DateTime retrievedAt,
  }) => ToolResponse(
    tool: tool,
    ok: false,
    category: category,
    mode: context.mode,
    message: 'ERROR: $reason',
    retrievedAt: retrievedAt,
    errorCode: code,
  );

  /// Validates strict tools against their declared [ToolParam] types. Lenient
  /// legacy tools keep their own coercion and only need a JSON object.
  static String? validateArgs(AgentTool tool, Map<String, dynamic> args) {
    if (!tool.strictArgs) return null;
    for (final param in tool.params) {
      final value = args[param.name] ?? _camelCase(args, param.name);
      if (param.required && _isEmpty(value)) {
        return 'Missing required argument "${param.name}".';
      }
      if (value == null) continue;
      final problem = _checkType(value, param.type);
      if (problem != null) {
        return 'Invalid "${param.name}": $problem';
      }
    }
    return null;
  }

  static bool _isEmpty(Object? value) {
    if (value == null) return true;
    if (value is String) return value.trim().isEmpty;
    if (value is Map) return value.isEmpty;
    if (value is List) return value.isEmpty;
    return false;
  }

  static Object? _camelCase(Map<String, dynamic> args, String key) {
    final parts = key.split('_');
    if (parts.length < 2) return null;
    final camel = parts.first +
        parts
            .skip(1)
            .map(
              (part) => part.isEmpty
                  ? ''
                  : '${part[0].toUpperCase()}${part.substring(1)}',
            )
            .join();
    return args[camel];
  }

  static String? _checkType(Object? value, String declared) {
    final variants = declared.split('|').map((part) => part.trim()).toList();
    for (final variant in variants) {
      if (_matchesType(value, variant)) return null;
    }
    return 'expected $declared, got ${value.runtimeType}.';
  }

  static bool _matchesType(Object? value, String raw) {
    final type = raw.replaceFirst(RegExp(r'\?$'), '').trim();
    if (type.startsWith('array<')) {
      if (value is! List) return false;
      final inner = type.substring(6, type.length - 1).trim();
      return value.every((item) => _matchesType(item, inner));
    }
    switch (type) {
      case 'string':
        return value is String;
      case 'number':
        return value is num && value.isFinite;
      case 'integer':
        return value is num && value.isFinite && value == value.roundToDouble();
      case 'boolean':
      case 'bool':
        return value is bool;
      case 'array':
      case 'list':
        return value is List;
      case 'object':
      case 'map':
        return value is Map;
      default:
        if (type.startsWith('enum:')) {
          final allowed = type.substring(5).split(',').map((s) => s.trim());
          return value is String && allowed.contains(value);
        }
        // Unknown custom types are left to the tool's own validation.
        return true;
    }
  }

  static String _safeError(Object error) {
    final text = error.toString();
    return text.length <= 200 ? text : '${text.substring(0, 199)}…';
  }
}
