import 'package:flutter/foundation.dart' show kIsWeb, debugPrint;

import '../ai/ai_generator.dart';
import '../ai/ai_json.dart';
import '../ai/ai_mode.dart';
import '../services/api_key_service.dart';
import '../ai/local_model_service.dart';
import 'agent_message.dart';

/// Error thrown when an agent LLM backend fails or is unusable.
class AgentLlmException implements Exception {
  const AgentLlmException(this.message);

  final String message;

  @override
  String toString() => 'AgentLlmException: $message';
}

/// Thin interface both API and Local agent backends implement.
///
/// Keeping this independent of `AiTextGenerator` lets the agent layer stay
/// testable and makes the "no silent fallback between modes" rule explicit:
/// each concrete LLM reports its own readiness and reason for failure.
abstract class AgentLlm {
  /// Completes [prompt], prepending [system] when supplied.
  Future<String> complete(String prompt, {String? system});

  /// Whether this backend can currently run a completion.
  Future<bool> isReady();

  /// Human-readable reason when [isReady] is false, otherwise null.
  String? get unavailableReason;

  /// The backend mode used by this LLM (API or Local).
  AiMode get mode;

  /// True for the on-device backend. Drives compact prompts and shorter
  /// history. API implementations keep the default.
  bool get isLocal => false;
}

/// API-backed agent LLM. Reuses the online Gemini client and the key from
/// flutter_secure_storage; no silent fallback to local mode.
class ApiAgentLlm extends AgentLlm {
  ApiAgentLlm({AiTextGenerator? generator})
    : _generator = generator ?? GeminiApiGenerator();

  final AiTextGenerator _generator;

  @override
  AiMode get mode => AiMode.api;

  @override
  bool get isLocal => false;

  @override
  String? get unavailableReason => 'No API key is configured.';

  @override
  Future<bool> isReady() async {
    try {
      // Bound the key-storage read so a stuck platform channel can never
      // freeze the agent on "Agent is working…" — it degrades to reporting
      // that no key is configured instead of hanging the turn forever.
      await ApiKeyStore.instance.ensureLoaded().timeout(
        const Duration(seconds: 5),
      );
      return ApiKeyStore.instance.hasActiveKey;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String> complete(String prompt, {String? system}) async {
    try {
      final result = await _generator.generate(
        prompt,
        system: system,
        json: true,
        temperature: 0.2,
        timeout: const Duration(seconds: 60),
      );
      // Debug logs only ever contain the raw model output, never the key.
      debugPrint('[AI Agent][api] raw model output: ${result.text}');
      return result.text;
    } catch (error) {
      throw AgentLlmException(_friendlyErrorMessage(error));
    }
  }

  /// Maps backend failures to user-friendly messages. Offline / unreachable
  /// errors never leak raw socket exceptions into the chat.
  static String _friendlyErrorMessage(Object error) {
    final text = error.toString();
    final lower = text.toLowerCase();
    if (lower.contains('socketexception') ||
        lower.contains('clientexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('connection refused') ||
        lower.contains('network')) {
      return 'The AI service is unreachable. Check your connection and try again.';
    }
    return AiJson.friendlyError(error);
  }
}

/// Local on-device agent LLM backed by `LocalModelService` and the
/// `flutter_llama` runtime (Gemma chat template, low temperature, bounded
/// output, stop at `<end_of_turn>`, cancellable).
class LocalAgentLlm extends AgentLlm {
  LocalAgentLlm({LocalModelService? modelService})
    : _modelService = modelService ?? LocalModelService.instance;

  final LocalModelService _modelService;
  final CancelToken _cancelToken = CancelToken();

  @override
  AiMode get mode => AiMode.local;

  @override
  bool get isLocal => true;

  /// Whether a local model is registered in persisted install metadata.
  ///
  /// Checked before any platform short-circuit so an imported `.gguf` (whose
  /// metadata persists even on platforms without a local runtime, such as web)
  /// is still recognized as installed.
  bool get hasInstalledModel => _modelService.hasInstalledModel;

  @override
  String? get unavailableReason {
    if (!hasInstalledModel) {
      return 'No local model is installed. Download or import one in Local AI settings.';
    }
    if (kIsWeb) {
      return 'Local mode is not available on web.';
    }
    return null;
  }

  @override
  Future<bool> isReady() async {
    if (!hasInstalledModel) return false;
    if (kIsWeb) return false;
    try {
      await _modelService.initialize();
    } catch (_) {
      return false;
    }
    return true;
  }

  /// Cancels any in-flight local generation.
  void cancel() => _cancelToken.cancel();

  @override
  Future<String> complete(String prompt, {String? system}) async {
    final ready = await isReady();
    if (!ready) {
      throw AgentLlmException(unavailableReason ?? 'Local model is not ready.');
    }
    final model = _modelService.firstInstalledModel;
    if (model == null) {
      throw const AgentLlmException('No local model is installed.');
    }

    final fullPrompt = _applyTemplate(system: system ?? '', conversation: prompt);
    final output = await _modelService.generateText(
      model: model,
      prompt: fullPrompt,
      cancel: _cancelToken,
      timeout: const Duration(seconds: 120),
      temperature: 0.2,
      maxTokens: 512,
      stopSequences: const ['<end_of_turn>'],
    );
    // Debug logs only ever contain the raw model output.
    debugPrint('[AI Agent][local] raw model output: $output');
    return output;
  }

  /// Flattens the system prompt plus the conversation into the Gemma chat
  /// template: `<start_of_turn>user…<end_of_turn>` / `<start_of_turn>model`.
  String _applyTemplate({
    required String system,
    required String conversation,
  }) {
    final buffer = StringBuffer();
    void turn(String role, String text) {
      buffer.write('<start_of_turn>');
      buffer.write(role);
      buffer.write('\n');
      buffer.write(text);
      buffer.write('\n<end_of_turn>');
    }

    if (system.trim().isNotEmpty) {
      turn('system', system.trim());
    }
    for (final group in _groupTurns(conversation)) {
      turn(group.role, group.text);
    }
    return buffer.toString();
  }

  /// Splits the conversation text (as built by [AgentService]) into
  /// (role, text) groups. `user` -> Gemma `user`, `assistant` -> Gemma `model`.
  List<({String role, String text})> _groupTurns(String conversation) {
    final groups = <List<String>>[];
    ChatRole? current;
    final texts = <String>[];

    void flush() {
      if (current != null) {
        groups.add([
          current == ChatRole.user ? 'user' : 'model',
          texts.join('\n'),
        ]);
      }
      texts.clear();
      current = null;
    }

    for (final rawLine in conversation.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      ChatRole? role;
      var text = line;
      final lower = line.toLowerCase();
      if (lower.startsWith('user:')) {
        role = ChatRole.user;
        text = line.substring(6).trim();
      } else if (lower.startsWith('assistant:')) {
        role = ChatRole.assistant;
        text = line.substring(12).trim();
      } else if (lower == 'user') {
        role = ChatRole.user;
        text = '';
      } else if (lower == 'assistant') {
        role = ChatRole.assistant;
        text = '';
      }
      if (role == null) continue;

      if (current != role) {
        flush();
        current = role;
      }
      if (text.isNotEmpty) texts.add(text);
    }
    flush();
    return [for (final group in groups) (role: group[0], text: group[1])];
  }
}
