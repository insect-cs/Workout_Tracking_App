import 'dart:convert';

import 'package:flutter/foundation.dart' show ValueNotifier, debugPrint;
import 'package:hive_ce_flutter/hive_ce_flutter.dart';

import 'agent_message.dart';
import 'tool_source.dart';

/// A single chat message as persisted in the `agent_chat` Hive box.
class AgentChatMessage {
  const AgentChatMessage({
    required this.id,
    required this.role,
    required this.text,
    this.toolActions = const [],
    required this.createdAt,
  });

  final String id;
  final ChatRole role;
  final String text;
  final List<ToolAction> toolActions;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'role': role.name,
        'text': text,
        'toolActions': [
          for (final action in toolActions)
            {
              'name': action.name,
              'args': action.args,
              'result': action.result,
              'executionId': action.executionId,
              'sources': [
                for (final source in action.sources) source.toJson(),
              ],
            },
        ],
        'createdAt': createdAt.toIso8601String(),
      };

  factory AgentChatMessage.fromJson(Map<String, dynamic> json) {
    return AgentChatMessage(
      id: json['id'] as String? ?? '',
      role: _stringToRole(json['role'] as String? ?? 'user'),
      text: json['text'] as String? ?? '',
      toolActions: (json['toolActions'] as List<dynamic>? ?? [])
          .whereType<Map>()
          .map(
            (entry) => ToolAction(
              name: entry['name'] as String? ?? '',
              args: (entry['args'] as Map?)?.map(
                    (key, value) => MapEntry(key.toString(), value),
                  ) ??
                  const <String, dynamic>{},
              result: entry['result'] as String?,
              executionId: (entry['executionId'] as String?) ?? '',
              sources: SourceAttribution.decodeList(entry['sources']),
            ),
          )
          .toList(),
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
    );
  }

  static ChatRole _stringToRole(String value) {
    switch (value) {
      case 'assistant':
        return ChatRole.assistant;
      case 'tool':
        return ChatRole.tool;
      case 'system':
        return ChatRole.system;
      default:
        return ChatRole.user;
    }
  }
}

/// The persisted agent conversation: transcript + selected mode.
class AgentChatHistory {
  const AgentChatHistory({this.messages = const [], this.mode = 'api'});

  final List<AgentChatMessage> messages;
  final String mode;

  static const int maxMessages = 200;

  Map<String, dynamic> toJson() => {
        'messages': [
          for (final message in messages) message.toJson(),
        ],
        'mode': mode,
      };

  factory AgentChatHistory.fromJson(Map<String, dynamic> json) {
    final rawMessages = json['messages'];
    final messages = <AgentChatMessage>[];
    if (rawMessages is List) {
      for (final raw in rawMessages) {
        if (raw is Map) {
          messages.add(
            AgentChatMessage.fromJson(Map<String, dynamic>.from(raw)),
          );
        }
      }
    }
    return AgentChatHistory(
      messages: messages,
      mode: json['mode'] as String? ?? 'api',
    );
  }

  AgentChatHistory copyWith({
    List<AgentChatMessage>? messages,
    String? mode,
  }) {
    return AgentChatHistory(
      messages: messages ?? this.messages,
      mode: mode ?? this.mode,
    );
  }

  /// Keeps only the most recent [maxMessages] entries.
  AgentChatHistory trimmed({int max = maxMessages}) {
    if (messages.length <= max) return this;
    return AgentChatHistory(
      messages: messages.sublist(messages.length - max),
      mode: mode,
    );
  }
}

/// Manual JSON-payload Hive adapter for [AgentChatHistory].
///
/// Registered manually (typeId 42) so the agent chat box works without codegen.
/// The payload is stored as a single JSON string to keep the schema stable and
/// avoid nested-adapter issues on web/IndexedDB.
class AgentChatHistoryAdapter extends TypeAdapter<AgentChatHistory> {
  @override
  final int typeId = 42;

  @override
  AgentChatHistory read(BinaryReader reader) {
    final raw = reader.readString();
    final decoded = jsonDecode(raw);
    if (decoded is Map<String, dynamic>) {
      return AgentChatHistory.fromJson(decoded);
    }
    return AgentChatHistory.fromJson(Map<String, dynamic>.from(decoded as Map));
  }

  @override
  void write(BinaryWriter writer, AgentChatHistory obj) {
    writer.writeString(jsonEncode(obj.toJson()));
  }
}

/// Device-local persistence for the AI agent chat transcript and the selected
/// chat mode.
///
/// The box is named `agent_chat` and uses the manual JSON adapter above (typeId
/// 42, previously unused by the app). The stored payload contains only chat
/// messages and the mode string - never API keys or any credential material.
class AgentHistoryStore {
  AgentHistoryStore._();

  static final AgentHistoryStore instance = AgentHistoryStore._();

  static const String _boxName = 'agent_chat';
  static const String _historyKey = '__current';

  Box<AgentChatHistory>? _box;
  bool _loaded = false;

  // Widget tests cannot await Hive CE's isolated box open, so the store can be
  // switched to an in-memory backing instead (mirrors TuiExecutionMonitor).
  bool _testMode = false;
  AgentChatHistory? _memory;

  bool get isLoaded => _loaded;

  /// Bumped whenever the stored conversation is wiped. Live chat controllers
  /// listen so deleting a session also clears an already-open chat screen.
  static final ValueNotifier<int> clearVersion = ValueNotifier<int>(0);

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    if (_testMode) {
      _loaded = true;
      return;
    }
    if (!Hive.isAdapterRegistered(AgentChatHistoryAdapter().typeId)) {
      Hive.registerAdapter(AgentChatHistoryAdapter());
    }
    try {
      _box = await Hive.openBox<AgentChatHistory>(_boxName);
    } catch (error) {
      // Recover from a stale/corrupt box instead of crashing the app.
      debugPrint('Agent history box open failed, recreating: $error');
      try {
        await Hive.deleteBoxFromDisk(_boxName);
      } catch (_) {}
      _box = await Hive.openBox<AgentChatHistory>(_boxName);
    }
    _loaded = true;
  }

  /// Returns the persisted history, or null when none exists yet.
  Future<AgentChatHistory?> load() async {
    await ensureLoaded();
    if (_testMode) return _memory;
    final box = _box!;
    if (box.isEmpty) return null;
    return box.get(_historyKey);
  }

  /// Persists the transcript (capped at [AgentChatHistory.maxMessages]) and
  /// the selected mode.
  Future<void> save(AgentChatHistory history) async {
    await ensureLoaded();
    if (_testMode) {
      _memory = history.trimmed();
      return;
    }
    await _box!.put(_historyKey, history.trimmed());
  }

  /// Wipes the persisted transcript (used by "Clear chat" and session
  /// deletion). Notifies live chat screens so they drop their in-memory copy.
  Future<void> clear() async {
    await ensureLoaded();
    if (_testMode) {
      _memory = null;
    } else {
      await _box!.delete(_historyKey);
    }
    clearVersion.value++;
  }

  /// Persists just the selected chat mode.
  Future<void> persistMode({required String mode}) async {
    final history = await load();
    await save((history ?? AgentChatHistory(mode: mode)).copyWith(mode: mode));
  }

  /// Loads the persisted selected chat mode, or null when absent.
  Future<String?> loadMode() async {
    final history = await load();
    return history?.mode;
  }

  /// Test-only: uses an in-memory store so widget tests never await Hive's
  /// isolated box open and start each case with an empty conversation.
  Future<void> resetForTesting() async {
    _testMode = true;
    _loaded = true;
    _box = null;
    _memory = null;
  }
}
