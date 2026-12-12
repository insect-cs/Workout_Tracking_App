import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ai/ai_mode.dart';
import '../agent/agent_controller.dart';
import '../agent/agent_history_store.dart';
import '../agent/agent_llm.dart';
import '../agent/agent_message.dart';
import '../agent/agent_tool.dart';
import '../agent/tool_source.dart';
import '../agent/tui_execution.dart';
import '../widgets/tui_execution_panel.dart';
import '../theme/app_colors.dart';

/// In-app AI agent chat screen.
///
/// Phase 5 wires the transcript, composer, mode switch, status chip, action
/// chips, confirmation card and cancel/typing UI to [AgentController].
class AgentChatScreen extends StatefulWidget {
  const AgentChatScreen({super.key});

  @override
  State<AgentChatScreen> createState() => _AgentChatScreenState();
}

class _AgentChatScreenState extends State<AgentChatScreen> {
  final AgentController _controller = AgentController();
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  bool _skipNextPersist = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _controller.addListener(_onControllerChanged);
    AgentHistoryStore.clearVersion.addListener(_onHistoryCleared);
    _restoreFromStore();
  }

  @override
  void dispose() {
    AgentHistoryStore.clearVersion.removeListener(_onHistoryCleared);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _textController.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onScroll() {}

  /// Session deletion and "Clear chat" wipe the store; drop the in-memory
  /// transcript too so the screen cannot re-save or redisplay old messages.
  void _onHistoryCleared() {
    if (!mounted) return;
    _textController.clear();
    _controller.cancelGeneration();
    _skipNextPersist = true;
    _controller.clearConversation();
    setState(() {});
  }

  void _onControllerChanged() {
    // The transcript, busy flag, pending action and mode all live in the
    // controller, so every notification must rebuild this screen. Without
    // setState the UI stays frozen and all input looks ignored.
    if (!mounted) return;
    setState(() {});
    // Auto-scroll to the newest message after the rebuilt list has laid out.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
    // Persist the current transcript + selected mode.
    _persistNow();
  }

  Future<void> _restoreFromStore() async {
    final clearVersion = AgentHistoryStore.clearVersion.value;
    final history = await AgentHistoryStore.instance.load();
    if (!mounted || clearVersion != AgentHistoryStore.clearVersion.value) {
      return;
    }
    _controller.setMessages([
      for (final message in history?.messages ?? const <AgentChatMessage>[])
        ChatMessage(
          role: message.role,
          text: message.text,
          toolActions: message.toolActions,
        ),
    ]);
    // Mode is deliberately NOT restored from chat history: the app-wide
    // AiModeController is the only source of truth, and restoring a stale chat
    // mode here used to flip selectors back after a user picked API/Local.
  }

  Future<void> _persistNow() async {
    if (_skipNextPersist) {
      _skipNextPersist = false;
      return;
    }
    final history = AgentChatHistory(
      messages: [
        for (final message in _controller.messages)
          AgentChatMessage(
            id: '${message.createdAt.millisecondsSinceEpoch}-${message.text.length}',
            role: message.role,
            text: message.text,
            toolActions: message.toolActions,
            createdAt: message.createdAt,
          ),
      ],
      mode: _controller.mode.name,
    );
    await AgentHistoryStore.instance.save(history);
  }

  Future<void> _openLocalModel() async {
    await Navigator.of(context).pushNamed('/local-model');
  }

  void _navigateForTool(String toolName) {
    switch (toolName) {
      case 'save_workout':
      case 'delete_workout':
        Navigator.of(context).pushNamed('/saved');
        break;
      case 'log_sleep':
        Navigator.of(context).pushNamed('/diet');
        break;
      case 'log_workout':
        Navigator.of(context).pushNamed('/logger');
        break;
      case 'add_food':
      case 'move_food':
      case 'remove_food':
      case 'get_day_log':
        Navigator.of(context).pushNamed('/diet');
        break;
      default:
        break;
    }
  }

  void _send(String text) {
    final value = text.trim();
    if (value.isEmpty) return;
    _controller.send(value);
    _textController.clear();
  }

  /// Execution records linked to a completed assistant message.
  List<TuiExecutionRecord> _executionsFor(ChatMessage message) {
    final records = <TuiExecutionRecord>[];
    for (final action in message.toolActions) {
      if (action.executionId.isEmpty) continue;
      final record = _controller.monitor.byId(action.executionId);
      if (record != null) records.add(record);
    }
    return records;
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    // The status chip + full-width mode dropdown overflow the app bar on a
    // typical phone. Keep the same actions but make them compact on screens
    // narrower than the app's 430px responsive breakpoint.
    final compact = MediaQuery.sizeOf(context).width < 430;
    final modeDropdown = DropdownButton<AiMode>(
      isExpanded: compact,
      value: controller.mode,
      items: const [
        DropdownMenuItem(
          value: AiMode.api,
          child: Text('API (Online)'),
        ),
        DropdownMenuItem(
          value: AiMode.local,
          child: Text('Local (Offline)'),
        ),
      ],
      onChanged: (value) async {
        if (value == null) return;
        try {
          await controller.setMode(value);
        } catch (error) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('$error'),
              backgroundColor: AppColors.rose,
            ),
          );
        }
      },
    );
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        title: Text(
          'AI Agent',
          style: GoogleFonts.spaceGrotesk(
            fontSize: compact ? 14 : 16,
            fontWeight: FontWeight.bold,
            letterSpacing: compact ? 0 : 0.8,
          ),
        ),
        actions: [
          if (controller.mode == AiMode.local)
            compact
                ? IconButton(
                    tooltip: 'Local model status',
                    icon: const Icon(Icons.memory, size: 18),
                    onPressed: _openLocalModel,
                  )
                : _AgentStatusChip(
                    controller: controller,
                    onTap: _openLocalModel,
                  ),
          PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'clear') {
                controller.clearConversation();
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: 'clear',
                child: Text('Clear chat'),
              ),
            ],
          ),
          if (compact)
            SizedBox(width: 116, child: modeDropdown)
          else
            modeDropdown,
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: controller.messages.isEmpty
                  ? _AgentEmptyState(onSuggest: _send)
                  : ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 16,
                      ),
                      itemCount: controller.messages.length,
                      itemBuilder: (context, index) {
                        final message = controller.messages[index];
                        switch (message.role) {
                          case ChatRole.user:
                            return _AgentUserBubble(text: message.text);
                          case ChatRole.assistant:
                            return _AgentAssistantBubble(
                              message: message,
                              onAction: (action) => _navigateForTool(action.name),
                              executions: _executionsFor(message),
                            );
                          case ChatRole.system:
                            return _AgentSystemNote(text: message.text);
                          case ChatRole.tool:
                            return _AgentToolBubble(text: message.text);
                        }
                      },
                    ),
            ),
            if (controller.pendingAction != null)
              _AgentConfirmationCard(
                pending: controller.pendingAction!,
                onConfirm: () {
                  _controller.confirmPending();
                },
                onCancel: () {
                  _controller.cancelPending();
                },
              ),
            if (controller.monitor.activeRecords.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 230),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final record
                          in controller.monitor.activeRecords.take(3))
                        TuiExecutionPanel(
                          record: record,
                          initiallyExpanded: true,
                          onCancel: _controller.cancelGeneration,
                        ),
                    ],
                  ),
                ),
              ),
            if (controller.isBusy)
              _AgentTypingIndicator(
                onCancel: _controller.cancelGeneration,
              ),
            _AgentComposer(
              textController: _textController,
              onSend: _send,
            ),
          ],
        ),
      ),
    );
  }
}

class _AgentStatusChip extends StatefulWidget {
  const _AgentStatusChip({
    required this.controller,
    required this.onTap,
  });

  final AgentController controller;
  final VoidCallback onTap;

  @override
  State<_AgentStatusChip> createState() => _AgentStatusChipState();
}

class _AgentStatusChipState extends State<_AgentStatusChip> {
  bool? _ready;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (widget.controller.mode != AiMode.local) {
      if (mounted) setState(() => _ready = true);
      return;
    }
    final llm = widget.controller.llm;
    if (llm is! LocalAgentLlm) {
      if (mounted) setState(() => _ready = true);
      return;
    }
    final ready = await llm.isReady();
    if (mounted) setState(() => _ready = ready);
  }

  /// Status label for the local backend: 'Ready', 'No model' or 'Unavailable'.
  ///
  /// 'No model' is only used when install metadata is actually missing. When a
  /// model IS installed but the backend is still not ready (local runtime
  /// unsupported on this platform, e.g. web, or a failed load), the chip must
  /// not report the user as having no model.
  String get _statusLabel {
    final mode = widget.controller.mode;
    final llm = widget.controller.llm;
    if (mode != AiMode.local) return 'Online';
    if (llm is! LocalAgentLlm) return 'Online';
    if (!llm.hasInstalledModel) return 'No model';
    return (_ready ?? true) ? 'Ready' : 'Unavailable';
  }

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: widget.onTap,
      child: Text(_statusLabel),
    );
  }
}

class _AgentEmptyState extends StatelessWidget {
  const _AgentEmptyState({required this.onSuggest});

  final void Function(String) onSuggest;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: AppColors.orangeSoft,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Icon(
                  Icons.smart_toy_outlined,
                  color: AppColors.primaryOrange,
                  size: 32,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'AI Agent',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textWhite,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Ask the agent to log workouts, add food or search your knowledge.',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: AppColors.textSlate,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 20),
              _AgentSuggestionButton(
                label: 'Log today\'s workout',
                onPressed: () => onSuggest('Log today\'s workout'),
              ),
              _AgentSuggestionButton(
                label: 'Add lunch',
                onPressed: () => onSuggest('Add lunch'),
              ),
              _AgentSuggestionButton(
                label: 'What did I eat today?',
                onPressed: () => onSuggest('What did I eat today?'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AgentSuggestionButton extends StatelessWidget {
  const _AgentSuggestionButton({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Align(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 280),
        child: OutlinedButton(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            side: BorderSide(color: AppColors.orangeBorder),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: AppColors.textWhite,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AgentUserBubble extends StatelessWidget {
  const _AgentUserBubble({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.primaryOrange,
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(16),
            bottomRight: Radius.circular(16),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            // Flexible lets a long message wrap instead of pushing the copy
            // button past the bubble's maxWidth on narrow screens.
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: Text(
                  text,
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    color: AppColors.onPrimary,
                    height: 1.45,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            _AgentCopyButton(text: text, color: AppColors.onPrimary),
          ],
        ),
      ),
    );
  }
}

class _AgentAssistantBubble extends StatelessWidget {
  const _AgentAssistantBubble({
    required this.message,
    required this.onAction,
    this.executions = const <TuiExecutionRecord>[],
  });

  final ChatMessage message;
  final void Function(ToolAction action) onAction;
  final List<TuiExecutionRecord> executions;

  @override
  Widget build(BuildContext context) {
    final sources = <SourceAttribution>[
      for (final action in message.toolActions) ...action.sources,
    ];
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 340),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.cardSurface,
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(16),
            bottomLeft: Radius.circular(16),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: Text(
                    message.text,
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      color: AppColors.textWhite,
                      height: 1.45,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                _AgentCopyButton(
                  text: message.text,
                  color: AppColors.textSlate,
                ),
              ],
            ),
            if (sources.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Sources',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSlate,
                ),
              ),
              for (final source in sources.take(3))
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: InkWell(
                    onTap: source.url.isEmpty
                        ? null
                        : () => launchUrl(
                          Uri.parse(source.url),
                          mode: LaunchMode.externalApplication,
                        ),
                    child: Text(
                      '• ${source.publisher} · ${source.domain}'
                      '${source.publishedAt == null ? '' : ' · ${source.publishedAt!.toIso8601String().substring(0, 10)}'}',
                      style: GoogleFonts.inter(
                        fontSize: 10,
                        color: AppColors.primaryOrange,
                        decoration: source.url.isEmpty
                            ? null
                            : TextDecoration.underline,
                      ),
                    ),
                  ),
                ),
            ],
            if (message.toolActions.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final action in message.toolActions)
                    _AgentActionChip(
                      action: action,
                      onTap: () => onAction(action),
                    ),
                ],
              ),
            ],
            if (executions.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final execution in executions)
                TuiExecutionPanel(record: execution),
            ],
          ],
        ),
      ),
    );
  }
}

class _AgentActionChip extends StatelessWidget {
  const _AgentActionChip({
    required this.action,
    required this.onTap,
  });

  final ToolAction action;
  final VoidCallback onTap;

  bool get isError =>
      action.result != null && action.result!.startsWith('ERROR:');

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: isError ? AppColors.rose : AppColors.orangeSoft,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            isError ? '✗ ${action.result}' : '✓ ${action.name}',
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: isError ? AppColors.rose : AppColors.primaryOrange,
            ),
          ),
        ),
      ),
    );
  }
}

/// Clipboard action shown on every user request and assistant response.
class _AgentCopyButton extends StatelessWidget {
  const _AgentCopyButton({required this.text, required this.color});

  final String text;
  final Color color;

  Future<void> _copy(BuildContext context) async {
    String message = 'Message copied';
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      message = 'Could not copy message';
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Copy message',
      icon: const Icon(Icons.content_copy, size: 15),
      color: color,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      visualDensity: VisualDensity.compact,
      onPressed: () => _copy(context),
    );
  }
}

class _AgentSystemNote extends StatelessWidget {
  const _AgentSystemNote({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(
          text,
          style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSlate),
        ),
      ),
    );
  }
}

class _AgentToolBubble extends StatelessWidget {
  const _AgentToolBubble({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 340),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Text(
          text,
          style: GoogleFonts.inter(
            fontSize: 12,
            color: AppColors.textSlate,
            fontStyle: FontStyle.italic,
          ),
        ),
      ),
    );
  }
}

class _AgentTypingIndicator extends StatelessWidget {
  const _AgentTypingIndicator({required this.onCancel});

  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          const CircularProgressIndicator(strokeWidth: 2),
          const SizedBox(width: 10),
          Text(
            'Agent is working…',
            style: GoogleFonts.inter(fontSize: 12, color: AppColors.textSlate),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: onCancel,
            child: Text('Cancel'),
          ),
        ],
      ),
    );
  }
}

class _AgentConfirmationCard extends StatelessWidget {
  const _AgentConfirmationCard({
    required this.pending,
    required this.onConfirm,
    required this.onCancel,
  });

  final PendingAction pending;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Card(
        color: AppColors.cardSurface,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Confirmation required',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textWhite,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                pending.summary,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: AppColors.textSlate,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: onCancel,
                    child: Text(
                      'Cancel',
                      style: GoogleFonts.inter(color: AppColors.textSlate),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: onConfirm,
                    child: Text('Confirm'),
                  ),
                ],
              ),            ],
          ),
        ),
      ),
    );
  }
}

class _AgentComposer extends StatelessWidget {
  const _AgentComposer({
    required this.textController,
    required this.onSend,
  });

  final TextEditingController textController;
  final void Function(String) onSend;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.background,
        border: Border(
          top: BorderSide(color: AppColors.border),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: textController,
                onSubmitted: onSend,
                decoration: InputDecoration(
                  hintText: 'Message the agent…',
                  filled: true,
                  fillColor: AppColors.cardSurface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: () => onSend(textController.text),
              child: const Icon(Icons.arrow_upward),
            ),
          ],
        ),
      ),
    );
  }
}
