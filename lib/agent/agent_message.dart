import 'tool_source.dart';

/// Who authored a message in the agent conversation.
enum ChatRole { user, assistant, tool, system }

/// A tool invocation the model requested (and, later, its result summary).
///
/// Execution lives in `AgentTool` / `ToolDispatcher`. [sources] preserves
/// attribution for external facts so it can be shown in the UI and persisted
/// with the transcript.
class ToolAction {
  const ToolAction({
    required this.name,
    required this.args,
    this.result,
    this.sources = const <SourceAttribution>[],
    this.executionId = '',
  });

  /// Tool name from the shared JSON protocol, e.g. `save_workout`.
  final String name;

  /// Raw arguments supplied by the model. Validate before using them.
  final Map<String, dynamic> args;

  /// Short human-readable result once the action has run.
  final String? result;

  /// Attribution returned by the tool (URLs, publishers, dates, retrieval).
  final List<SourceAttribution> sources;

  /// Correlates this action with a live TUI execution record.
  final String executionId;
}

/// One message in the agent chat transcript.
class ChatMessage {
  ChatMessage({
    required this.role,
    required this.text,
    List<ToolAction> toolActions = const [],
    DateTime? createdAt,
  }) : toolActions = List.unmodifiable(toolActions),
       createdAt = createdAt ?? DateTime.now();

  factory ChatMessage.user(String text) =>
      ChatMessage(role: ChatRole.user, text: text);

  factory ChatMessage.assistant(
    String text, {
    List<ToolAction> toolActions = const [],
  }) => ChatMessage(
    role: ChatRole.assistant,
    text: text,
    toolActions: toolActions,
  );

  factory ChatMessage.tool(String text) =>
      ChatMessage(role: ChatRole.tool, text: text);

  final ChatRole role;
  final String text;

  /// Actions executed to produce an assistant message, for compact UI rows.
  final List<ToolAction> toolActions;

  final DateTime createdAt;
}
