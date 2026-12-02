import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../ai/ai_mode.dart';
import '../agent/tool_source.dart';
import '../agent/tui_execution.dart';
import '../theme/app_colors.dart';

/// Compact, expandable terminal-style panel for one tool execution.
///
/// Shows mode, connectivity, tool metadata, target, sanitized request, stages,
/// source attribution, verification and the final result/error. It never
/// contains credentials or raw request bodies.
class TuiExecutionPanel extends StatefulWidget {
  const TuiExecutionPanel({
    super.key,
    required this.record,
    this.initiallyExpanded = false,
    this.onCancel,
  });

  final TuiExecutionRecord record;
  final bool initiallyExpanded;
  final VoidCallback? onCancel;

  @override
  State<TuiExecutionPanel> createState() => _TuiExecutionPanelState();
}

class _TuiExecutionPanelState extends State<TuiExecutionPanel> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  void didUpdateWidget(covariant TuiExecutionPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.record.id != widget.record.id) {
      _expanded = widget.initiallyExpanded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final border = record.isInternet
        ? AppColors.orangeBorder
        : AppColors.emeraldBorder;
    final accent = record.isInternet
        ? AppColors.primaryOrange
        : AppColors.emerald;
    final statusColor = _statusColor(record.status);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      margin: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.cardInset,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(
                  children: [
                    Icon(
                      record.isInternet ? Icons.public : Icons.terminal,
                      size: 15,
                      color: accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '> ${record.tool}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textWhite,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        record.statusLabel.toUpperCase(),
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          color: statusColor,
                        ),
                      ),
                    ),
                    AnimatedRotation(
                      turns: _expanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: Icon(
                        Icons.expand_more,
                        size: 16,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              child: _expanded
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _meta(
                            'mode',
                            record.mode == AiMode.local
                                ? 'Local (GGUF)'
                                : 'API',
                          ),
                          _meta(
                            'network',
                            record.isInternet
                                ? (record.online ? 'connected' : 'offline')
                                : 'not required',
                          ),
                          _meta(
                            'category',
                            record.isInternet ? 'Internet' : 'Local',
                          ),
                          if (record.target.isNotEmpty)
                            _meta('target', record.target),
                          if (record.requestSummary.isNotEmpty)
                            _meta('request', record.requestSummary),
                          _meta('verify', record.verification),
                          const SizedBox(height: 6),
                          Text(
                            'EXECUTION LOG',
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textMuted,
                            ),
                          ),
                          const SizedBox(height: 4),
                          for (final event in record.stages) _stage(event),
                          if (record.sources.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              'SOURCES',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textMuted,
                              ),
                            ),
                            for (final source in record.sources.take(5))
                              _source(source),
                          ],
                          if (record.resultSummary.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              record.status == TuiExecutionStatus.failed
                                  ? 'ERROR DETAILS'
                                  : 'RESULT',
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textMuted,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              record.resultSummary,
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 10,
                                color: AppColors.textLight,
                                height: 1.4,
                              ),
                            ),
                          ],
                          if (record.isActive && widget.onCancel != null)
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton(
                                onPressed: widget.onCancel,
                                child: Text('Cancel execution'),
                              ),
                            ),
                        ],
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
        ),
      ),
    );
  }

  Widget _meta(String key, String value) => Padding(
    padding: const EdgeInsets.only(top: 3),
    child: Text(
      '$key: ${value.length > 160 ? '${value.substring(0, 159)}…' : value}',
      style: TextStyle(
        fontFamily: 'monospace',
        fontSize: 10,
        color: AppColors.textLight,
      ),
    ),
  );

  Widget _stage(TuiStageEvent event) {
    final time =
        '${event.at.hour.toString().padLeft(2, '0')}:'
        '${event.at.minute.toString().padLeft(2, '0')}:'
        '${event.at.second.toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(
        '[$time] ${event.stage.label}${event.detail.isEmpty ? '' : ' · ${event.detail}'}',
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 9.5,
          color: event.stage == TuiStage.failed
              ? AppColors.rose
              : AppColors.textSlate,
          height: 1.35,
        ),
      ),
    );
  }

  Widget _source(SourceAttribution source) {
    final subtitle = [
      if (source.publishedLabel.isNotEmpty) source.publishedLabel,
      if (source.publishedAt != null)
        source.publishedAt!.toIso8601String().substring(0, 10),
      source.domain,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: InkWell(
        onTap: source.url.isEmpty
            ? null
            : () => launchUrl(
              Uri.parse(source.url),
              mode: LaunchMode.externalApplication,
            ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '• ${source.title}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 10,
                color: AppColors.primaryOrange,
              ),
            ),
            Text(
              '  $subtitle',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 9,
                color: AppColors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Color _statusColor(TuiExecutionStatus status) => switch (status) {
    TuiExecutionStatus.pending => AppColors.amber,
    TuiExecutionStatus.running => AppColors.primaryOrange,
    TuiExecutionStatus.completed => AppColors.emerald,
    TuiExecutionStatus.failed => AppColors.rose,
    TuiExecutionStatus.cancelled => AppColors.textMuted,
  };
}
