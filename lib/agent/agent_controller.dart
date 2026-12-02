import 'package:flutter/foundation.dart';

import '../ai/ai_json.dart';
import 'agent_llm.dart';
import '../ai/ai_mode.dart';
import 'agent_message.dart';
import 'agent_service.dart';
import 'agent_tool.dart';
import 'tui_execution.dart';

/// ChangeNotifier backing the agent chat screen.
///
/// Phase 1 exposes the transcript and busy flag only. Phase 2 connects [send]
/// to [AgentService] (API/Local selection, tool loop, errors).
class AgentController extends ChangeNotifier {
  AgentController({
    AgentService? service,
    AiModeController? modeController,
    TuiExecutionMonitor? monitor,
  })  : _modeController = modeController ?? AiModeController.instance,
        monitor = monitor ?? TuiExecutionMonitor.instance {
    _service = service;
    // The app-wide controller is the single source of truth: start from it and
    // follow later changes made on the Local Model screen or elsewhere.
    _mode = _modeController.mode;
    _modeController.addListener(_onGlobalModeChanged);
    this.monitor.addListener(_onExecutionChanged);
  }

  AgentService? _service;
  final AiModeController _modeController;
  final List<ChatMessage> _messages = <ChatMessage>[];

  bool _isBusy = false;
  bool _disposed = false;

  AiMode _mode = AiMode.api;
  AgentLlm? _llm;

  /// Live tool-execution log. Every stage update notifies this controller so
  /// the chat panel can rebuild without blocking input.
  final TuiExecutionMonitor monitor;

  void _onExecutionChanged() => _notify();

  List<ChatMessage> get messages => List.unmodifiable(_messages);

  bool get isBusy => _isBusy;

  AgentService? get service {
    // Lazily build the backend from the current mode so a chat can accept
    // user input before any explicit mode switch (or persisted-mode restore)
    // has happened.
    if (_service == null) {
      _llm ??= _mode == AiMode.local ? LocalAgentLlm() : ApiAgentLlm();
      _service = AgentService(llm: _llm!);
    }
    return _service;
  }

  /// The AI mode selected for this chat. Synced with the app-wide
  /// [AiModeController] so the rest of the app stays consistent.
  AiMode get mode => _mode;

  AgentLlm? get llm => _llm;

  AiModeController get modeController => _modeController;

  /// Set when a destructive tool is waiting for user confirmation.
  PendingAction? get pendingAction => _uiPendingAction ?? _service?.pendingAction;

  PendingAction? _uiPendingAction;

  @override
  void dispose() {
    _disposed = true;
    _modeController.removeListener(_onGlobalModeChanged);
    monitor.removeListener(_onExecutionChanged);
    super.dispose();
  }

  /// Replaces the transcript (used when restoring persisted history).
  void setMessages(List<ChatMessage> messages) {
    _messages
      ..clear()
      ..addAll(messages);
    _notify();
  }

  /// Selects the backend globally and for this chat.
  ///
  /// [AiModeController.requestMode] validates the prerequisite (active API key
  /// or installed local model) and persists the choice. On failure it throws
  /// and nothing changes, so no selector can pretend a switch happened.
  Future<void> setMode(AiMode newMode) async {
    await _modeController.requestMode(newMode);
    _applyLocalMode(newMode, announce: true, force: true);
  }

  /// Legacy helper kept for old persisted chat history. The app now treats
  /// [AiModeController] as authoritative and never restores mode from chat.
  Future<void> restoreMode(String mode) async {
    final newMode = mode == 'local' ? AiMode.local : AiMode.api;
    await _modeController.requestMode(newMode);
    _applyLocalMode(newMode, announce: false, force: true);
  }

  /// Mirrors a mode change made outside the chat (Local Model screen, tests).
  void _onGlobalModeChanged() {
    final global = _modeController.mode;
    if (global != _mode) _applyLocalMode(global, announce: false);
  }

  /// Rebuilds this chat's backend from [newMode] without writing back to the
  /// global controller — that is already done by the caller.
  void _applyLocalMode(
    AiMode newMode, {
    required bool announce,
    bool force = false,
  }) {
    if (_mode == newMode && !force) return;
    _mode = newMode;
    _llm = newMode == AiMode.local ? LocalAgentLlm() : ApiAgentLlm();
    _service = AgentService(llm: _llm!);

    if (announce) {
      final note = newMode == AiMode.local
          ? 'Switched to Local mode.'
          : 'Switched to API mode.';
      _messages.add(ChatMessage(
        role: ChatRole.system,
        text: note,
      ));
    }
    _cancelInFlight();
    _notify();
  }

  /// Cancels an in-flight local generation, if any.
  void _cancelInFlight() {
    final llm = _llm;
    if (llm is LocalAgentLlm) {
      llm.cancel();
    }
  }

  /// Cancels the in-flight agent turn.
  void cancelGeneration() {
    _cancelInFlight();
    monitor.cancelAllActive();
  }

  /// Adds the user message and runs the agent turn, appending the reply.
  Future<void> send(String input) async {
    final text = input.trim();
    final service = this.service;
    if (text.isEmpty || _isBusy || service == null) return;

    _messages.add(ChatMessage.user(text));
    _isBusy = true;
    _notify();

    try {
      final result = await service.send(text);
      _messages.add(ChatMessage.assistant(
        result.reply,
        toolActions: result.toolActions,
      ));
      if (result.pendingAction != null) {
        _uiPendingAction = result.pendingAction;
      }
    } catch (error) {
      _messages.add(ChatMessage.assistant(AiJson.friendlyError(error)));
    } finally {
      _isBusy = false;
      _notify();
    }
  }

  /// Runs a previously returned pending destructive action after the user
  /// confirms it.
  Future<void> confirmPending() async {
    final service = _service;
    final pending = _uiPendingAction;
    if (service == null || pending == null) return;
    _uiPendingAction = null;

    final result = await service.confirm();
    final action = result.toolActions.isNotEmpty
        ? result.toolActions.first
        : ToolAction(name: pending.toolName, args: pending.args);
    _messages.add(ChatMessage.assistant(
      result.reply,
      toolActions: [action],
    ));
    _notify();
  }

  /// Discards a pending destructive action without changing state.
  Future<void> cancelPending() async {
    final service = _service;
    if (service == null) return;
    final hadPending = service.pendingAction != null;
    await service.cancel();
    _uiPendingAction = null;
    if (hadPending) {
      _messages.add(ChatMessage.assistant('Cancelled. Nothing was changed.'));
    }
    _notify();
  }

  void clearConversation() {
    _messages.clear();
    _uiPendingAction = null;
    _service?.clearHistory();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }
}
