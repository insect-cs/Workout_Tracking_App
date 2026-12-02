import '../ai/ai_mode.dart';
import 'tool_source.dart';

/// Whether a tool runs entirely on-device or needs verified internet access.
enum ToolCategory { local, internet }

/// A destructive action that must be confirmed by the user before it runs.
class PendingAction {
  const PendingAction({
    required this.toolName,
    required this.args,
    required this.summary,
  });

  /// Original tool name, e.g. `remove_food`.
  final String toolName;

  /// Fully-resolved arguments (ids, dates) needed to execute the action.
  final Map<String, dynamic> args;

  /// Short question shown in the confirmation UI/model reply.
  final String summary;
}

/// Outcome of running one agent tool.
///
/// [message] always starts with `OK: ` or `ERROR: ` so it can be fed straight
/// back to the model. Destructive tools return an `OK:` result carrying a
/// [pendingAction] — the action has *not* been performed yet.
///
/// [data] is a structured, JSON-serializable payload for the controller/UI;
/// [sources] carries attribution for any external (or bundled knowledge) facts
/// and [errorCode] gives the model a stable machine-readable failure reason.
class ToolResult {
  const ToolResult._({
    required this.ok,
    required this.message,
    this.data,
    this.sources = const <SourceAttribution>[],
    this.structured,
    this.errorCode,
    this.pendingAction,
  });

  factory ToolResult.success(
    String detail, {
    Map<String, dynamic>? data,
    List<SourceAttribution>? sources,
    Map<String, dynamic>? structured,
  }) => ToolResult._(
    ok: true,
    message: 'OK: $detail',
    data: data,
    sources: sources ?? const <SourceAttribution>[],
    structured: structured,
  );

  factory ToolResult.failure(
    String reason, {
    Map<String, dynamic>? data,
    List<SourceAttribution>? sources,
    String? errorCode,
  }) => ToolResult._(
    ok: false,
    message: 'ERROR: $reason',
    data: data,
    sources: sources ?? const <SourceAttribution>[],
    errorCode: errorCode,
  );

  factory ToolResult.pending(
    PendingAction action, {
    Map<String, dynamic>? data,
    List<SourceAttribution>? sources,
  }) => ToolResult._(
    ok: true,
    message: 'OK: Confirmation required: ${action.summary}',
    data: data,
    sources: sources ?? const <SourceAttribution>[],
    pendingAction: action,
  );

  /// Builds a result from a dispatcher-produced structured payload.
  factory ToolResult.fromStructured({
    required bool ok,
    required String message,
    Map<String, dynamic>? data,
    List<SourceAttribution>? sources,
    Map<String, dynamic>? structured,
    String? errorCode,
    PendingAction? pendingAction,
  }) => ToolResult._(
    ok: ok,
    message: message,
    data: data,
    sources: sources ?? const <SourceAttribution>[],
    structured: structured,
    errorCode: errorCode,
    pendingAction: pendingAction,
  );

  final bool ok;

  /// Full status line: `OK: ...` or `ERROR: ...`.
  final String message;

  /// Optional structured payload for the controller/UI.
  final Map<String, dynamic>? data;

  /// Attribution for facts included in the result.
  final List<SourceAttribution> sources;

  /// The same payload as [data] without envelope fields, for direct consumers.
  final Map<String, dynamic>? structured;

  /// Stable failure code (`offline`, `unsupported_tool`, `invalid_arguments`,
  /// `source_unavailable`, ...). Null on success.
  final String? errorCode;

  /// Set when the tool needs explicit user confirmation.
  final PendingAction? pendingAction;

  bool get isPending => pendingAction != null;
}

/// Typed description of one tool argument.
class ToolParam {
  const ToolParam({
    required this.name,
    required this.type,
    this.required = true,
    this.description = '',
  });

  final String name;
  final String type;
  final bool required;
  final String description;
}

/// A single in-app action the model is allowed to request.
///
/// Tools must call existing state or services (never raw Hive writes). They are
/// the *only* executable surface exposed to a model: no shell commands, no
/// model-generated scripts and no unrestricted code are ever evaluated.
class AgentTool {
  const AgentTool({
    required this.name,
    required this.description,
    required this.params,
    required this.run,
    this.isDestructive = false,
    this.category = ToolCategory.local,
    this.allowedModes = const {AiMode.api, AiMode.local},
    this.fallbackTool,
    this.strictArgs = false,
  });

  final String name;
  final String description;

  /// Typed required/optional parameters.
  final List<ToolParam> params;

  /// Destructive tools return a [PendingAction] instead of mutating state.
  final bool isDestructive;

  /// Local tools work offline. Internet tools require network connectivity.
  final ToolCategory category;

  /// Both AI modes may request every registered tool by default. A tool can
  /// narrow this set by passing [allowedModes].
  final Set<AiMode> allowedModes;

  /// Local tool to use when this tool cannot be executed (e.g. offline).
  final String? fallbackTool;

  /// When true, [ToolDispatcher] validates argument types before execution.
  /// Legacy app tools keep lenient coercion so small local models still work.
  final bool strictArgs;

  bool get requiresNetwork => category == ToolCategory.internet;

  final Future<ToolResult> Function(Map<String, dynamic> args) run;

  /// Backwards-compatible alias for [run].
  Future<ToolResult> execute(Map<String, dynamic> args) => run(args);

  /// Compact schema used in the model prompt.
  String get arguments => params
      .map(
        (param) => '"${param.name}":${param.type}${param.required ? '' : '?'}',
      )
      .join(', ');
}

/// Name-indexed set of available [AgentTool]s.
///
/// The dispatcher extends this with permissions, connectivity checks,
/// structured results and safe fallbacks; plain registries remain usable by
/// older call sites and tests.
class ToolRegistry {
  ToolRegistry({List<AgentTool> tools = const []})
    : _tools = {for (final tool in tools) tool.name: tool};

  final Map<String, AgentTool> _tools;

  List<AgentTool> get tools => List.unmodifiable(_tools.values);

  AgentTool? find(String name) => _tools[name];

  bool contains(String name) => _tools.containsKey(name);

  void register(AgentTool tool) => _tools[tool.name] = tool;

  void unregister(String name) => _tools.remove(name);

  /// Runs a model-requested tool by name.
  ///
  /// Unknown names and thrown errors become ordinary failed [ToolResult]s so a
  /// malformed model response can never crash the chat.
  Future<ToolResult> run(String name, Map<String, dynamic> args) async {
    final tool = _tools[name];
    if (tool == null) {
      return ToolResult.failure('Unknown tool "$name".', errorCode: 'unsupported_tool');
    }
    try {
      return await tool.run(args);
    } catch (error) {
      return ToolResult.failure(
        'The action failed: ${_safeError(error)}',
        errorCode: 'tool_failed',
      );
    }
  }

  static String _safeError(Object error) {
    final text = error.toString();
    return text.length <= 200 ? text : '${text.substring(0, 199)}…';
  }
}
