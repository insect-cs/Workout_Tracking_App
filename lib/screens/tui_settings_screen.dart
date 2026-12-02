import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../agent/agent_tool.dart';
import '../agent/agent_tools_app.dart';
import '../agent/tool_network.dart';
import '../agent/tui_execution.dart';
import '../theme/app_colors.dart';
import '../widgets/app_dialog.dart';
import '../widgets/tui_execution_panel.dart';

/// Dedicated settings/dashboard screen for the live tool-execution runtime.
///
/// It reads the same [TuiExecutionMonitor] the chat uses, so runtime status,
/// history and statistics update reactively while a tool is running.
class TuiSettingsScreen extends StatefulWidget {
  const TuiSettingsScreen({
    super.key,
    this.onBack,
    this.monitor,
    this.tools,
    this.connectivityCheck,
  });

  final VoidCallback? onBack;

  /// Injectable for tests; defaults to the app-wide singleton.
  final TuiExecutionMonitor? monitor;

  /// Injectable tool list; defaults to the agent's registered tools.
  final List<AgentTool>? tools;

  /// Injectable connectivity check (also keeps widget tests free of timers).
  final Future<bool> Function()? connectivityCheck;

  @override
  State<TuiSettingsScreen> createState() => _TuiSettingsScreenState();
}

class _TuiSettingsScreenState extends State<TuiSettingsScreen> {
  late final TuiExecutionMonitor _monitor;
  late final List<AgentTool> _tools;
  bool _online = false;
  bool _checking = true;
  int _storageBytes = 0;

  @override
  void initState() {
    super.initState();
    _monitor = widget.monitor ?? TuiExecutionMonitor.instance;
    _tools = widget.tools ?? AppAgentTools().tools;
    _monitor.addListener(_onChanged);
    unawaited(_refreshConnectivity());
    unawaited(_refreshStorage());
  }

  @override
  void dispose() {
    _monitor.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _refreshConnectivity() async {
    final check = widget.connectivityCheck ?? ToolConnectivity().isOnline;
    final online = await check();
    if (!mounted) return;
    setState(() {
      _online = online;
      _checking = false;
    });
  }

  Future<void> _refreshStorage() async {
    final bytes = await _monitor.storageBytes();
    if (!mounted) return;
    setState(() => _storageBytes = bytes);
  }

  Future<void> _confirmClear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        backgroundColor: AppColors.cardSurface,
        title: Text(
          'Clear TUI memory?',
          style: GoogleFonts.spaceGrotesk(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: AppColors.textWhite,
          ),
        ),
        content: Text(
          'Removes all stored execution history and statistics from this '
          'device. Active executions will keep running but will no longer be '
          'logged.',
          style: GoogleFonts.inter(
            fontSize: 13,
            color: AppColors.textSlate,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _monitor.clear();
    await _refreshStorage();
  }

  List<AgentTool> get _localTools =>
      _tools.where((tool) => tool.category == ToolCategory.local).toList();

  List<AgentTool> get _internetTools =>
      _tools.where((tool) => tool.category == ToolCategory.internet).toList();

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _monitor,
      builder: (context, _) {
        return Scaffold(
          backgroundColor: AppColors.background,
          appBar: AppBar(
            title: Text('TUI Execution Monitor'),
            actions: [
              IconButton(
                tooltip: 'Refresh status',
                onPressed: () {
                  unawaited(_refreshConnectivity());
                  unawaited(_refreshStorage());
                },
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 430),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                  children: [
                    _buildHeader(),
                    const SizedBox(height: 14),
                    _buildRuntimeCard(),
                    const SizedBox(height: 14),
                    _sectionLabel('CONNECTIVITY'),
                    const SizedBox(height: 6),
                    _buildConnectivityCard(),
                    const SizedBox(height: 14),
                    _sectionLabel('TOOL REGISTRY'),
                    const SizedBox(height: 6),
                    _buildToolCard(
                      label: 'LOCAL TOOLS (${_localTools.length})',
                      tools: _localTools,
                      color: AppColors.emerald,
                    ),
                    const SizedBox(height: 10),
                    _buildToolCard(
                      label: 'INTERNET TOOLS (${_internetTools.length})',
                      tools: _internetTools,
                      color: AppColors.primaryOrange,
                    ),
                    const SizedBox(height: 14),
                    _sectionLabel('EXECUTION STATISTICS'),
                    const SizedBox(height: 6),
                    _buildStatsCard(),
                    const SizedBox(height: 14),
                    _sectionLabel('STORAGE'),
                    const SizedBox(height: 6),
                    _buildStorageCard(),
                    const SizedBox(height: 14),
                    _sectionLabel('EXECUTION HISTORY'),
                    const SizedBox(height: 6),
                    _buildHistoryCard(),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader() {
    return Row(
      children: [
        if (widget.onBack != null)
          InkWell(
            onTap: widget.onBack,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: AppColors.surfaceLow,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.arrow_back, color: AppColors.textWhite),
            ),
          ),
        if (widget.onBack != null) const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'LIVE TOOL RUNTIME',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textWhite,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                'Terminal view of agent tool execution',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  color: AppColors.textSlate,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRuntimeCard() {
    final active = _monitor.activeRecords.length;
    final ready = _monitor.isLoaded;
    return _card(
      border: AppColors.orangeBorder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _monoLine('runtime', ready ? 'ready' : 'memory-only', AppColors.emerald),
          _monoLine(
            'executions',
            '${_monitor.totalExecutions}',
            AppColors.textWhite,
          ),
          _monoLine(
            'active',
            '$active',
            active > 0 ? AppColors.primaryOrange : AppColors.textSlate,
          ),
          _monoLine(
            'stream',
            'broadcast',
            AppColors.textSlate,
          ),
        ],
      ),
    );
  }

  Widget _buildConnectivityCard() {
    final text = _checking
        ? 'checking…'
        : _online
            ? 'connected'
            : 'offline';
    final color = _checking
        ? AppColors.amber
        : _online
            ? AppColors.emerald
            : AppColors.rose;
    return _card(
      border: _online ? AppColors.emeraldBorder : AppColors.border,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _monoLine('connectivity', text, color),
          _monoLine(
            'internet tools',
            _online ? 'available' : 'unavailable (local tools still work)',
            _online ? AppColors.emerald : AppColors.amber,
          ),
          _monoLine(
            'allowlist',
            'https + approved domains only',
            AppColors.textSlate,
          ),
        ],
      ),
    );
  }

  Widget _buildToolCard({
    required String label,
    required List<AgentTool> tools,
    required Color color,
  }) {
    return _card(
      border: color == AppColors.emerald
          ? AppColors.emeraldBorder
          : AppColors.orangeBorder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          const SizedBox(height: 6),
          if (tools.isEmpty)
            _monoLine('tools', 'none registered', AppColors.textMuted),
          for (final tool in tools)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '> ${tool.name}',
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 10,
                  color: AppColors.textLight,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStatsCard() {
    return _card(
      border: AppColors.border,
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          _statTileInt(
            'PENDING',
            _monitor.countByStatus(TuiExecutionStatus.pending),
          ),
          _statTileInt(
            'RUNNING',
            _monitor.countByStatus(TuiExecutionStatus.running),
          ),
          _statTileInt(
            'COMPLETED',
            _monitor.countByStatus(TuiExecutionStatus.completed),
          ),
          _statTileInt(
            'FAILED',
            _monitor.countByStatus(TuiExecutionStatus.failed),
          ),
          _statTileInt(
            'CANCELLED',
            _monitor.countByStatus(TuiExecutionStatus.cancelled),
          ),
          _statTileInt('INTERNET', _monitor.internetExecutions),
          _statTile('AVG TIME', _formatDuration(_monitor.averageDuration)),
        ],
      ),
    );
  }

  Widget _buildStorageCard() {
    return _card(
      border: AppColors.border,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _monoLine('box', TuiExecutionMonitor.boxName, AppColors.textWhite),
          _monoLine('records', '${_monitor.totalExecutions}', AppColors.textSlate),
          _monoLine('disk usage', _formatBytes(_storageBytes), AppColors.textSlate),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _confirmClear,
              icon: const Icon(Icons.delete_sweep_outlined, size: 16),
              label: Text('Clear TUI Memory'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.rose,
                side: BorderSide(color: AppColors.rose.withValues(alpha: 0.5)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHistoryCard() {
    final records = _monitor.records;
    return _card(
      border: AppColors.border,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (records.isEmpty)
            _monoLine('history', 'empty', AppColors.textMuted),
          for (final record in records.take(30))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: TuiExecutionPanel(record: record),
            ),
        ],
      ),
    );
  }

  Widget _card({required Color border, required Widget child}) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: AppColors.cardSurface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: border),
    ),
    child: child,
  );

  Widget _sectionLabel(String text) => Text(
    text,
    style: GoogleFonts.spaceGrotesk(
      fontSize: 11,
      fontWeight: FontWeight.bold,
      letterSpacing: 0.9,
      color: AppColors.primaryOrange,
    ),
  );

  Widget _monoLine(String key, String value, Color color) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: RichText(
      text: TextSpan(
        children: [
          TextSpan(
            text: '$key: ',
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 10,
              color: AppColors.textMuted,
            ),
          ),
          TextSpan(
            text: value,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 10,
              color: color,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _statTile(String label, String value) => Container(
    width: 92,
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(
      color: AppColors.cardInset,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: AppColors.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 8.5,
            color: AppColors.textMuted,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          style: GoogleFonts.spaceGrotesk(
            fontSize: 15,
            fontWeight: FontWeight.bold,
            color: AppColors.textWhite,
          ),
        ),
      ],
    ),
  );

  Widget _statTileInt(String label, int value) =>
      _statTile(label, value.toString());

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  static String _formatDuration(Duration duration) {
    if (duration == Duration.zero) return '0 ms';
    if (duration.inMilliseconds < 1000) return '${duration.inMilliseconds} ms';
    return '${(duration.inMilliseconds / 1000).toStringAsFixed(1)} s';
  }
}
