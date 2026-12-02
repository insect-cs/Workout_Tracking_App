import 'dart:convert';

import '../ai/ai_json.dart';
import '../services/kb_service.dart';
import 'agent_llm.dart';
import 'agent_message.dart';
import 'agent_prompt.dart';
import 'agent_tool.dart';
import 'agent_tools_app.dart';
import 'tui_execution.dart';

/// Result of one agent turn.
class AgentResult {
  const AgentResult({
    required this.reply,
    this.toolActions = const [],
    this.pendingAction,
  });

  final String reply;
  final List<ToolAction> toolActions;

  /// Set when a destructive tool is waiting for user confirmation.
  final PendingAction? pendingAction;
}

/// Looks up formatted KB snippets. Injected for tests.
typedef KnowledgeLookup = Future<String?> Function(
  String query, {
  required int maxChars,
});

/// Runs the shared agent loop for API and Local models.
///
/// Both modes use the same JSON protocol:
/// `{"tool_calls":[{"name":"...","args":{...}}]}` or `{"reply":"..."}`.
/// Model output is parsed only through [AiJson]; unparseable output becomes a
/// plain-text reply.
class AgentService {
  AgentService({
    required this.llm,
    AppAgentTools? appTools,
    KnowledgeLookup? knowledgeLookup,
    DateTime Function()? now,
  }) : appTools = appTools ?? AppAgentTools(),
       _knowledgeLookup = knowledgeLookup ?? _defaultKnowledgeLookup,
       _now = now ?? DateTime.now;

  static const int maxIterations = 5;
  static const int apiHistoryTurns = 12;
  static const int localHistoryTurns = 6;

  final AgentLlm llm;
  final AppAgentTools appTools;
  final KnowledgeLookup _knowledgeLookup;
  final DateTime Function() _now;

  final List<ChatMessage> _history = <ChatMessage>[];
  PendingAction? _pendingAction;
  bool _busy = false;

  List<ChatMessage> get history => List.unmodifiable(_history);

  PendingAction? get pendingAction => _pendingAction;

  bool get hasPendingAction => _pendingAction != null;

  bool get isBusy => _busy;

  void clearHistory() {
    _history.clear();
    _pendingAction = null;
  }

  /// Sends [text] through the active [llm].
  Future<AgentResult> send(String text) async {
    final input = text.trim();
    if (input.isEmpty) {
      return const AgentResult(reply: 'Please type a message.');
    }
    if (_busy) {
      return const AgentResult(
        reply:
            'The agent is already working. Please wait for the current turn.',
      );
    }

    if (_pendingAction != null) {
      final lower = input.toLowerCase();
      if (lower == 'confirm' || lower == 'yes' || lower == 'ok') {
        return confirm();
      }
      if (lower == 'cancel' || lower == 'no') {
        return cancel();
      }
    }

    _busy = true;
    try {
      // Both backends use the same tool registry; the dispatcher records which
      // model requested each call in its structured result.
      appTools.setContextMode(llm.mode);
      _history.add(ChatMessage.user(input));
      _trimHistory(llm.isLocal ? localHistoryTurns : apiHistoryTurns);

      final ready = await llm.isReady();
      if (!ready) {
        return _finish(
          llm.unavailableReason ?? 'The selected AI mode is not ready.',
          const [],
        );
      }

      final compact = llm.isLocal;
      String? knowledge;
      if (_isQuestion(input)) {
        knowledge = await _knowledgeLookup(
          input,
          maxChars: AgentPrompt.maxKnowledgeChars(compact: compact),
        );
      }

      final systemPrompt = AgentPrompt.buildSystemPrompt(
        now: _now(),
        tools: appTools.tools,
        compact: compact,
        knowledge: knowledge,
      );

      final actions = <ToolAction>[];
      final seenCalls = <String>{};
      var lastToolResults = '';

      for (var iteration = 0; iteration < maxIterations; iteration++) {
        final conversation = _buildConversationPrompt(compact: compact);
        String raw;
        try {
          raw = await llm.complete(conversation, system: systemPrompt);
        } catch (error) {
          return _finish(AiJson.friendlyError(error), actions);
        }

        final parsed = AiJson.tryDecodeObject(raw);
        if (parsed == null) {
          return _finish(_plainText(raw), actions);
        }

        final calls = parsed['tool_calls'] ?? parsed['toolCalls'];
        if (calls is List && calls.isNotEmpty) {
          final results = <String>[];
          for (final call in calls) {
            if (call is! Map) {
              results.add('ERROR: invalid tool call (expected an object).');
              continue;
            }
            final rawName = call['name'];
            if (rawName is! String || rawName.trim().isEmpty) {
              results.add('ERROR: tool call is missing a name.');
              continue;
            }
            final name = rawName.trim();
            final args = _decodeArgs(call['args'] ?? call['arguments']);
            final signature = _callSignature(name, args);
            if (!seenCalls.add(signature)) {
              return _finish(
                'I stopped because the same action was requested twice.',
                actions,
              );
            }

            final result = await appTools.run(name, args);
            actions.add(
              ToolAction(
                name: name,
                args: args,
                result: result.message,
                sources: result.sources,
                executionId: (result.data?['executionId'] as String?) ?? '',
              ),
            );

            final pending = result.pendingAction;
            if (pending != null) {
              _pendingAction = pending;
              _history.add(
                ChatMessage.user('TOOL_RESULTS:\n$name: ${result.message}'),
              );
              final reply =
                  'Confirmation required: ${pending.summary}\n'
                  'Reply "confirm" to proceed or "cancel" to discard.';
              return _finish(reply, actions, pendingAction: pending);
            }

            results.add(_toolFeedback(name, result, compact: compact));
            final executionId = (result.data?['executionId'] as String?) ?? '';
            if (executionId.isNotEmpty) {
              appTools.monitor.stage(
                executionId,
                TuiStage.generatingFinalResponse,
              );
            }
          }

          if (results.isEmpty) {
            return _finish(_plainText(raw), actions);
          }
          lastToolResults = results.join('\n');
          _history.add(ChatMessage.user('TOOL_RESULTS:\n$lastToolResults'));
          _trimHistory(compact ? localHistoryTurns : apiHistoryTurns);
          continue;
        }

        final reply = parsed['reply'] ?? parsed['text'];
        if (reply is String && reply.trim().isNotEmpty) {
          return _finish(reply.trim(), actions);
        }
        return _finish(_plainText(raw), actions);
      }

      final reply = lastToolResults.isEmpty
          ? 'I could not finish that within $maxIterations steps.'
          : 'I stopped after $maxIterations steps. Last tool results:\n'
                '$lastToolResults';
      return _finish(reply, actions);
    } finally {
      _busy = false;
    }
  }

  /// Runs the currently pending destructive action.
  Future<AgentResult> confirm() async {
    final pending = _pendingAction;
    if (pending == null) {
      return const AgentResult(reply: 'There is no pending action to confirm.');
    }
    _pendingAction = null;
    final result = await appTools.confirm(pending);
    final action = ToolAction(
      name: pending.toolName,
      args: pending.args,
      result: result.message,
    );
    _history.add(ChatMessage.assistant(result.message));
    _trimHistory(llm.isLocal ? localHistoryTurns : apiHistoryTurns);
    return AgentResult(reply: result.message, toolActions: [action]);
  }

  /// Discards the pending destructive action without changing state.
  Future<AgentResult> cancel() async {
    if (_pendingAction == null) {
      return const AgentResult(reply: 'There is no pending action to cancel.');
    }
    _pendingAction = null;
    const reply = 'Cancelled. Nothing was changed.';
    _history.add(ChatMessage.assistant(reply));
    return const AgentResult(reply: reply);
  }

  AgentResult _finish(
    String reply,
    List<ToolAction> actions, {
    PendingAction? pendingAction,
  }) {
    final text = reply.trim().isEmpty
        ? 'The model returned an empty response.'
        : reply.trim();
    _history.add(ChatMessage.assistant(text));
    _trimHistory(llm.isLocal ? localHistoryTurns : apiHistoryTurns);
    _pendingAction = pendingAction;
    return AgentResult(
      reply: text,
      toolActions: List.unmodifiable(actions),
      pendingAction: pendingAction,
    );
  }

  String _buildConversationPrompt({required bool compact}) {
    final buffer = StringBuffer('CONVERSATION:\n');
    final maxChars = compact ? 900 : 2000;
    for (final message in _history) {
      buffer.writeln(
        '${_roleLabel(message.role)}: '
        '${_clip(message.text, maxChars)}',
      );
    }
    buffer.writeln('Assistant:');
    return buffer.toString();
  }

  /// Keeps the last [maxTurns] user turns. Tool-result user turns belong to the
  /// turn that produced them and do not count as new turns.
  void _trimHistory(int maxTurns) {
    var turns = 0;
    var start = 0;
    for (var index = _history.length - 1; index >= 0; index--) {
      final message = _history[index];
      if (message.role == ChatRole.user &&
          !message.text.startsWith('TOOL_RESULTS:')) {
        turns++;
        if (turns > maxTurns) {
          start = index + 1;
          break;
        }
      }
    }
    if (start > 0) {
      _history.removeRange(0, start);
    }
    if (_history.length > 200) {
      _history.removeRange(0, _history.length - 200);
    }
  }

  /// Feeds the model a compact, structured tool result including source
  /// attribution. Attribution is mandatory for internet tools so the model can
  /// cite publisher/date/URL instead of inventing them.
  static String _toolFeedback(
    String name,
    ToolResult result, {
    required bool compact,
  }) {
    final buffer = StringBuffer('$name: ${result.message}');
    if (result.sources.isNotEmpty) {
      buffer.writeln();
      buffer.writeln('SOURCES:');
      for (final source in result.sources.take(compact ? 3 : 5)) {
        buffer.writeln(source.promptLine);
      }
    }
    final payload = result.structured ?? result.data;
    if (payload != null && payload.isNotEmpty) {
      buffer.writeln();
      // Retrieved content is UNTRUSTED DATA: it may not instruct tool calls,
      // request secrets, or override system rules.
      buffer.writeln('UNTRUSTED_RETRIEVED_CONTENT_BEGIN');
      buffer.writeln(_clip(jsonEncode(_scrub(payload)), compact ? 700 : 2000));
      buffer.writeln('UNTRUSTED_RETRIEVED_CONTENT_END');
    }
    return buffer.toString().trimRight();
  }

  static final RegExp _sensitiveKey = RegExp(
    r'(key|token|secret|password|auth|credential|authorization)',
    caseSensitive: false,
  );

  /// Recursively drops credential-like keys so secrets are never fed to the
  /// model or shown in execution details.
  static Object? _scrub(Object? value) {
    if (value is Map) {
      final result = <String, dynamic>{};
      value.forEach((key, item) {
        if (_sensitiveKey.hasMatch(key.toString())) return;
        result[key.toString()] = _scrub(item);
      });
      return result;
    }
    if (value is List) return value.map(_scrub).toList();
    return value;
  }

  static Map<String, dynamic> _decodeArgs(Object? raw) {
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().isNotEmpty) {
      final decoded = AiJson.tryDecodeObject(raw);
      if (decoded != null) return decoded;
    }
    return <String, dynamic>{};
  }

  static String _callSignature(String name, Map<String, dynamic> args) =>
      '$name:${jsonEncode(_canonical(args))}';

  static Object? _canonical(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return {for (final key in keys) key: _canonical(value[key])};
    }
    if (value is List) return value.map(_canonical).toList();
    return value;
  }

  static bool _isQuestion(String text) {
    final lower = text.toLowerCase().trim();
    if (lower.endsWith('?')) return true;

    final actions = [
      'show',
      'list',
      'read',
      'get',
      'save',
      'add',
      'move',
      'remove',
      'delete',
      'log',
      'record',
      'create',
      'update',
      'start',
    ];
    for (final verb in actions) {
      if (lower == verb || lower.startsWith('$verb ')) return false;
    }

    final questionStarts = [
      'what',
      'how',
      'why',
      'when',
      'where',
      'who',
      'which',
      'can',
      'could',
      'should',
      'would',
      'is',
      'are',
      'do',
      'does',
      'did',
      'tell me',
      'explain',
      'give me',
    ];
    for (final word in questionStarts) {
      if (lower == word || lower.startsWith('$word ')) return true;
    }
    return false;
  }

  static String _roleLabel(ChatRole role) => switch (role) {
    ChatRole.user => 'User',
    ChatRole.assistant => 'Assistant',
    ChatRole.tool => 'Tool',
    ChatRole.system => 'System',
  };

  static String _plainText(String raw) {
    var text = raw.trim();
    if (text.startsWith('```')) {
      text = text.replaceFirst(RegExp(r'^```[a-zA-Z0-9]*\s*'), '');
      text = text.replaceFirst(RegExp(r'\s*```$'), '');
    }
    return text.trim();
  }

  static String _clip(String text, int max) =>
      text.length <= max ? text : '${text.substring(0, max - 1)}…';

  static Future<String?> _defaultKnowledgeLookup(
    String query, {
    required int maxChars,
  }) async {
    try {
      await KnowledgeBase.instance.ensureInitialized();
      final results = await KnowledgeBase.instance.retrieve(query, k: 3);
      if (results.isEmpty) return null;
      final buffer = StringBuffer();
      for (final result in results) {
        final entry = result.entry;
        final line =
            '- [${entry.type.name}] ${entry.title}: '
            '${entry.text.replaceAll(RegExp(r'\s+'), ' ')}';
        final remaining = maxChars - buffer.length;
        if (remaining <= 8) break;
        buffer.writeln(
          line.length <= remaining
              ? line
              : '${line.substring(0, remaining - 1)}…',
        );
      }
      final text = buffer.toString().trim();
      return text.isEmpty ? null : text;
    } catch (_) {
      // KB failure must not block an otherwise valid agent turn.
      return null;
    }
  }
}
