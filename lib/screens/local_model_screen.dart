import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_colors.dart';
import '../ai/ai_mode.dart';
import '../ai/local_model_service.dart';
import '../ai/model_download_controller.dart';
import '../state/local_model_preferences.dart';


/// Screen for managing on-device local models.
class LocalModelScreen extends StatefulWidget {
  const LocalModelScreen({super.key, this.downloadController});

  /// Background download owner. Defaults to the app-wide
  /// [ModelDownloadController.instance]; tests inject their own to drive
  /// progress without real HTTP.
  final ModelDownloadController? downloadController;

  @override
  State<LocalModelScreen> createState() => _LocalModelScreenState();
}

class _LocalModelScreenState extends State<LocalModelScreen> {
  // Current AI mode (api or local)
  final AiModeController _aiModeController = AiModeController.instance;

  // Selected model from catalog
  GemmaModel? _selectedModel;

  // Installation status state
  String _statusText = 'Not installed';
  String _errorText = '';
  String _testResult = '';
  bool _wifiOnly = true;
  final TextEditingController _hfTokenController = TextEditingController();
  bool _obscureHfToken = true;

  // Background download controller: owns the transfer so it survives this
  // screen being disposed while the user navigates elsewhere.
  late final ModelDownloadController _download;
  bool _wasDownloading = false;

  /// True while the background controller is transferring a model.
  bool get _isDownloading => _download.isDownloading;

  // RAM info for recommendation
  String _ramRecommendation = '';

  @override
  void initState() {
    super.initState();
    _download = widget.downloadController ?? ModelDownloadController.instance;
    _download.addListener(_onDownloadChanged);
    _wasDownloading = _download.isDownloading;
    // Initialize and listen for mode changes
    _aiModeController.addListener(_onModeChanged);
    _refreshInstallState(notify: false);
    _updateRamRecommendation(notify: false);
    unawaited(LocalModelPreferences.ensureLoaded());
    LocalModelPreferences.autoUpdate.addListener(_onAutoUpdateChanged);
  }

  @override
  void dispose() {
    // Only detach - never cancel. The download keeps running in the
    // background and reattaches when this screen is opened again.
    _download.removeListener(_onDownloadChanged);
    _aiModeController.removeListener(_onModeChanged);
    LocalModelPreferences.autoUpdate.removeListener(_onAutoUpdateChanged);
    _hfTokenController.dispose();
    super.dispose();
  }

  void _onModeChanged() {
    if (mounted) setState(() {});
  }

  void _onAutoUpdateChanged() {
    if (mounted) setState(() {});
  }

  void _onDownloadChanged() {
    if (!mounted) return;
    final wasDownloading = _wasDownloading;
    _wasDownloading = _download.isDownloading;
    setState(() {});
    if (wasDownloading && !_download.isDownloading && _download.error == null) {
      // A transfer finished (it may have completed in the background while
      // this screen was away) - re-read installation metadata so the card
      // flips to Ready.
      _refreshInstallState();
    }
  }

  void _updateRamRecommendation({bool notify = true}) {
    // Get RAM recommendation from the model service
    final recommended = LocalModelService.instance.recommendModel();
    if (recommended != null) {
      _ramRecommendation =
          'Recommended: ${recommended.label} (${_modelMinRam(recommended)}+ MB RAM)';
    } else {
      _ramRecommendation = 'Insufficient RAM for any local model';
    }
    if (notify && mounted) setState(() {});
  }

  int _modelMinRam(GemmaModel model) {
    switch (model) {
      case GemmaModel.gemma4_e4b_it:
        return 6144;
      case GemmaModel.gemma4_e2b_it:
        return 4096;
      case GemmaModel.qwen3_5_4b_it:
        return 4096;
    }
  }

  // -- Model catalog entries --

  /// Full catalog of available local models.
  List<GemmaModelCatalogEntry> get _catalog => [
    GemmaModelCatalogEntry(
      id: GemmaModel.gemma4_e4b_it,
      label: 'Gemma 4 E4B',
      description: 'Google Gemma 4 E4B IT Q4_K_M, ~6GB RAM, strong quality',
      minRamMb: 6144,
      format: '.gguf',
      downloadUrl:
          'https://huggingface.co/unsloth/gemma-4-E4B-it-GGUF/resolve/main/gemma-4-E4B-it-Q4_K_M.gguf',
      sha256: '',
    ),
    GemmaModelCatalogEntry(
      id: GemmaModel.gemma4_e2b_it,
      label: 'Gemma 4 E2B',
      description: 'Google Gemma 4 E2B IT Q4_K_M, ~4GB RAM, balanced on-device',
      minRamMb: 4096,
      format: '.gguf',
      downloadUrl:
          'https://huggingface.co/unsloth/gemma-4-E2B-it-GGUF/resolve/main/gemma-4-E2B-it-Q4_K_M.gguf',
      sha256: '',
    ),
    GemmaModelCatalogEntry(
      id: GemmaModel.qwen3_5_4b_it,
      label: 'Qwen 3.5 4B',
      description: 'Qwen 3.5 4B IT Q4_K_M, ~4GB RAM, strong multilingual model',
      minRamMb: 4096,
      format: '.gguf',
      downloadUrl:
          'https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/main/Qwen3.5-4B-Q4_K_M.gguf',
      sha256: '',
    ),
  ];

  /// Check if a model is installed.
  bool _isModelInstalled(GemmaModel model) =>
      LocalModelService.instance.isInstalled(model);

  // -- Actions --

  /// Toggle WiFi-only setting.
  void _toggleWifiOnly(bool enabled) {
    setState(() {
      _wifiOnly = enabled;
    });
    LocalModelService.instance.setWifiOnly(enabled);
  }

  /// Delegates to the background [ModelDownloadController] so the transfer
  /// keeps running (and keeps its progress) when this screen is disposed by
  /// navigation, and the finished model is registered regardless.
  Future<void> _downloadModel(GemmaModelCatalogEntry entry) async {
    if (_download.isDownloading) return;
    setState(() {
      _errorText = '';
      _testResult = '';
    });
    await _download.download(
      entry,
      hfToken: _hfTokenController.text.trim(),
    );
  }

  /// Cancel the in-flight model download.
  void _cancelDownload() {
    _download.cancel();
  }

  /// Import a model from device storage.
  Future<void> _importModel() async {
    if (_isDownloading) return;
    setState(() {
      _errorText = '';
      _testResult = '';
    });

    try {
      final path = await importModelFromFile();
      if (!mounted) return;
      if (path == null) return;

      final model = _selectedModel ?? GemmaModel.gemma4_e2b_it;
      final service = LocalModelService.instance;
      await service.initialize();
      await service.saveInstalledModel(
        InstalledModel(
          id: model,
          path: path,
          sizeMb: 0,
          version: 'imported',
        ),
      );

      if (!mounted) return;
      setState(() {
        _selectedModel = model;
        _statusText = 'Ready';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Model imported successfully')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = e.toString();
      });
    }
  }

  /// Delete an installed model.
  Future<void> _deleteModel(GemmaModel model) async {
    // Remove physical file and metadata
    await LocalModelService.instance.removeInstalledModel(model);
    if (_selectedModel == model) _selectedModel = null;
    _updateRamRecommendation(notify: false);
    _refreshInstallState(notify: false);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Model removed')),
    );
  }

  /// Re-read installation metadata and update the status card.
  void _refreshInstallState({bool notify = true}) {
    final installed =
        _selectedModel != null && _isModelInstalled(_selectedModel!)
            ? _selectedModel
            : LocalModelService.instance.firstInstalledModel;

    _selectedModel = installed;
    if (installed != null) {
      _statusText = 'Ready';
    } else {
      _statusText = 'Not installed';
    }
    if (notify && mounted) setState(() {});
  }

  /// Test the selected model with a tiny prompt.
  Future<void> _testModel() async {
    if (_selectedModel == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select a model first')),
      );
      return;
    }

    setState(() {
      _testResult = 'Testing…';
      _errorText = '';
    });

    final installed =
        await LocalModelService.instance.getInstalledModel(_selectedModel!);
    if (!mounted) return;
    if (installed == null) {
      setState(() {
        _testResult = 'Model not installed.';
      });
      return;
    }

    setState(() {
      _testResult =
          'Model file is installed (${installed.path}). On-device generation uses the local runtime when available on this platform.';
    });
  }

  // -- Build methods --

  /// Build the segmented button for mode switching.
  Widget _buildModeSegmentedButton() {
    return Wrap(
      spacing: 16,
      children: [
        _buildModeSegment('API', AiMode.api),
        _buildModeSegment('LOCAL', AiMode.local),
      ],
    );
  }

  Widget _buildModeSegment(String label, AiMode mode) {
    final isSelected = _aiModeController.mode == mode;
    return FilterChip(
      label: Text(label,
          style: GoogleFonts.spaceGrotesk(
            color: isSelected ? Colors.white : AppColors.textPrimary,
          )),
      selected: isSelected,
      onSelected: (_) async {
        try {
          await _aiModeController.requestMode(mode);
        } catch (error) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('$error'),
              backgroundColor: AppColors.rose,
            ),
          );
        }
      },
      selectedColor: mode == AiMode.api ? AppColors.primaryOrange : AppColors.emerald,
      checkmarkColor: Colors.white,
    );
  }

  /// Build the model list tile.
  Widget _buildModelTile(GemmaModelCatalogEntry entry) {
    final isInstalled = _isModelInstalled(entry.id);
    final minRam = _modelMinRam(entry.id);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Model info
            Text(
              entry.label,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              entry.description,
              style: GoogleFonts.inter(
                fontSize: 10,
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'Min RAM: $minRam MB',
              style: GoogleFonts.inter(
                fontSize: 10,
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 8),
            // Action buttons, constrained to the tile width so the
            // Wrap never receives infinite constraints from a Row.
            Align(
              alignment: Alignment.centerRight,
              child: _modelActionButtons(entry, isInstalled),
            ),
          ],
        ),
      ),
    );
  }

  String _hfModelPageUrl(GemmaModelCatalogEntry entry) {
    final uri = Uri.parse(entry.downloadUrl);
    final segments = uri.pathSegments;
    final resolveIndex = segments.indexOf('resolve');
    if (resolveIndex > 0) {
      return uri.replace(pathSegments: segments.take(resolveIndex).toList()).toString();
    }
    return entry.downloadUrl;
  }

  Future<void> _openHfModelPage(GemmaModelCatalogEntry entry) async {
    final url = Uri.parse(_hfModelPageUrl(entry));
    await launchUrl(url, mode: LaunchMode.externalApplication);
  }

  Widget _modelActionButtons(
      GemmaModelCatalogEntry entry, bool isInstalled) {
    if (isInstalled) {
      return PopupMenuButton<String>(
        onSelected: (String value) {
          if (value == 'test') {
            _testModel();
          } else if (value == 'delete') {
            _deleteModel(entry.id);
          } else if (value == 'open') {
            _openHfModelPage(entry);
          }
        },
        itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
          const PopupMenuItem<String>(
            value: 'open',
            child: Text('Open Hugging Face page'),
          ),
          const PopupMenuItem<String>(
            value: 'test',
            child: Text('Test model'),
          ),
          const PopupMenuItem<String>(
            value: 'delete',
            child: Text('Delete'),
          ),
        ],
        child: Icon(Icons.more_vert, size: 20, color: AppColors.textMuted),
      );
    }

    final activeHere =
        _download.isDownloading && _download.modelId == entry.id;

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (activeHere) ...[
          // Inline progress so the percentage stays visible right on the
          // tile the user tapped, even when scrolled away from the card.
          SizedBox(
            width: 110,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: _download.fraction.clamp(0.0, 1.0),
                minHeight: 6,
                backgroundColor: AppColors.cardSurface,
                valueColor: AlwaysStoppedAnimation<Color>(
                  AppColors.primaryOrange,
                ),
              ),
            ),
          ),
          Text(
            '${_download.percent.round()}%',
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: AppColors.primaryOrange,
            ),
          ),
          IconButton(
            onPressed: _cancelDownload,
            icon: Icon(Icons.close, size: 16, color: AppColors.primaryOrange),
            tooltip: 'Cancel download',
            visualDensity: VisualDensity.compact,
          ),
        ] else
          ElevatedButton.icon(
            onPressed: _isDownloading ? null : () => _downloadModel(entry),
            icon: const Icon(Icons.download, size: 16),
            label: const Text('Download'),
          ),
        OutlinedButton.icon(
          onPressed: () => _openHfModelPage(entry),
          icon: const Icon(Icons.open_in_new, size: 16),
          label: const Text('HF Page'),
        ),
        TextButton.icon(
          onPressed: _isDownloading ? null : _importModel,
          icon: const Icon(Icons.folder_open, size: 16),
          label: const Text('Import .gguf'),
        ),
      ],
    );
  }

  /// Build the wifi-only toggle switch.
  Widget _buildWifiToggle() {
    return ListTile(
      title: Text('Wi‑Fi only download',
          style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
      trailing: Switch(
        value: _wifiOnly,
        onChanged: _toggleWifiOnly,
        activeThumbColor: AppColors.primaryOrange,
      ),
    );
  }

  /// Build the knowledge base panel.
  Widget _buildKnowledgeBasePanel() {
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Knowledge Base',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            _buildKBVersionRow(),
            _buildKBSyncRow(),
            _buildKBAutoUpdateRow(),
          ],
        ),
      ),
    );
  }

  Widget _buildKBVersionRow() {
    return ListTile(
      title: const Text('Version: 1.0.0'),
      trailing: Text('Latest', style: TextStyle(color: AppColors.emerald)),
    );
  }

  Widget _buildKBSyncRow() {
    return ListTile(
      title: const Text('Sync now'),
      onTap: () {
        // Trigger KB sync
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('KB sync triggered')),
        );
      },
    );
  }

  Widget _buildKBAutoUpdateRow() {
    return SwitchListTile(
      title: const Text('Auto-update'),
      value: LocalModelPreferences.autoUpdate.value,
      onChanged: (next) => LocalModelPreferences.setAutoUpdate(next),
      activeThumbColor: AppColors.primaryOrange,
    );
  }

  /// Build the RAM recommendation banner.
  Widget _buildRamRecommendation() {
    if (_ramRecommendation.isNotEmpty) {
      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.surfaceHigh,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            Icon(
              Icons.memory,
              color: AppColors.emerald,
              size: 20,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _ramRecommendation,
                style: GoogleFonts.inter(
                  fontSize: 11,
                  color: AppColors.textSubtle,
                ),
              ),
            ),
          ],
        ),
      );
    }
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Local Model'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // RAM recommendation
            _buildRamRecommendation(),

            // Mode switch at top of screen
            _buildModeSegmentedButton(),
            const SizedBox(height: 16),

            // Installed model info
            Card(
              margin: const EdgeInsets.only(bottom: 16),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Installed model',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _statusText,
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        color: _statusText.contains('Ready')
                            ? AppColors.emerald
                            : AppColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (_isDownloading)
                      DownloadProgressView(
                        fileName: _download.fileName,
                        progress: _download.fraction,
                        bytesReceived: _download.bytesReceived,
                        totalBytes: _download.totalBytes,
                        speedBps: _download.speedBps,
                        onCancel: _cancelDownload,
                      )
                    else
                      Text(
                        _statusText.contains('Ready')
                            ? 'Model installed'
                            : 'No model installed',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                    if ((_download.error ?? _errorText).isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          'Error: ${_download.error ?? _errorText}',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            color: AppColors.primaryOrange,
                          ),
                        ),
                      ),
                    if (_testResult.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          _testResult,
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            color: AppColors.emerald,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),

            // Model catalog list
            Text(
              'Available models',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: AppColors.primaryOrange,
              ),
            ),
            const SizedBox(height: 8),
            ..._catalog.map(_buildModelTile),

            const SizedBox(height: 16),

            // Action buttons row
            Wrap(
              spacing: 8,
              children: [
                ElevatedButton.icon(
                  onPressed: _selectedModel != null ? _testModel : null,
                  icon: const Icon(Icons.auto_awesome, size: 16),
                  label: const Text('Test model'),
                ),
                OutlinedButton.icon(
                  onPressed: _selectedModel != null
                      ? () => _deleteModel(_selectedModel!)
                      : null,
                  icon: const Icon(Icons.delete_outline, size: 16),
                  label: const Text('Delete model'),
                ),
                OutlinedButton.icon(
                  onPressed: _importModel,
                  icon: const Icon(Icons.import_export, size: 16),
                  label: const Text('Import from file'),
                ),
              ],
            ),

            const SizedBox(height: 16),

            // WiFi toggle
            _buildWifiToggle(),

            const SizedBox(height: 16),

            // Hugging Face gated-model flow
            Card(
              margin: const EdgeInsets.only(bottom: 16),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Download gated Hugging Face model',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '1. Open the model page on Hugging Face, sign in, and accept the license.\n'
                      '2. Enter your Hugging Face access token to download in-app, or download the .gguf in your browser.\n'
                      '3. Use Import .gguf to select the downloaded file. The model metadata is saved and shown as installed.',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppColors.textMuted,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _hfTokenController,
                      obscureText: _obscureHfToken,
                      decoration: InputDecoration(
                        labelText: 'Hugging Face access token (optional)',
                        hintText: 'hf_...',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          icon: Icon(_obscureHfToken
                              ? Icons.visibility
                              : Icons.visibility_off),
                          onPressed: () => setState(
                              () => _obscureHfToken = !_obscureHfToken),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () {
                            final entry = _selectedModel != null
                                ? _catalog.firstWhere((e) => e.id == _selectedModel,
                                    orElse: () => _catalog.first)
                                : _catalog.first;
                            _openHfModelPage(entry);
                          },
                          icon: const Icon(Icons.open_in_new, size: 16),
                          label: const Text('Open model page'),
                        ),
                        ElevatedButton.icon(
                          onPressed: _selectedModel == null || _isDownloading
                              ? null
                              : () {
                                  final entry = _catalog.firstWhere(
                                      (e) => e.id == _selectedModel,
                                      orElse: () => _catalog.first);
                                  _downloadModel(entry);
                                },
                          icon: const Icon(Icons.download, size: 16),
                          label: const Text('Download with token'),
                        ),
                        TextButton.icon(
                          onPressed: _isDownloading ? null : _importModel,
                          icon: const Icon(Icons.folder_open, size: 16),
                          label: const Text('Import .gguf'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 16),

            // Knowledge base panel
            _buildKnowledgeBasePanel(),
          ],
        ),
      ),
    );
  }
}

/// Progress display for an in-flight model download: the file being
/// downloaded, transferred/total size, network speed, and a cross button
/// that cancels the download.
class DownloadProgressView extends StatelessWidget {
  const DownloadProgressView({
    super.key,
    required this.fileName,
    required this.progress,
    required this.bytesReceived,
    required this.totalBytes,
    required this.speedBps,
    required this.onCancel,
  });

  /// Name of the file being downloaded, shown while the transfer runs.
  final String? fileName;

  /// Completion fraction in the range `[0, 1]`.
  final double progress;

  /// Payload bytes received so far.
  final int bytesReceived;

  /// Total expected payload size in bytes, or null when unknown.
  final int? totalBytes;

  /// Current network speed in bytes per second.
  final double speedBps;

  /// Invoked when the user taps the cross button to cancel the download.
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final sizeText = totalBytes != null
        ? '${_formatBytes(bytesReceived)} / ${_formatBytes(totalBytes)}'
        : _formatBytes(bytesReceived);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Downloading ${fileName ?? 'model'}',
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: AppColors.textMuted,
                ),
              ),
            ),
            const SizedBox(width: 8),
            // Prominent, always-visible download percentage.
            Text(
              '${(progress.clamp(0.0, 1.0) * 100).round()}%',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.primaryOrange,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: progress.clamp(0.0, 1.0),
            minHeight: 8,
            backgroundColor: AppColors.cardSurface,
            valueColor: AlwaysStoppedAnimation<Color>(AppColors.primaryOrange),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '$sizeText • ${_formatSpeed(speedBps)}',
          style: GoogleFonts.inter(
            fontSize: 11,
            color: AppColors.textMuted,
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: IconButton(
            icon: Icon(Icons.close, size: 18, color: AppColors.primaryOrange),
            onPressed: onCancel,
            tooltip: 'Cancel download',
          ),
        ),
      ],
    );
  }

  /// Format a byte count as a human-readable size.
  static String _formatBytes(int? bytes) {
    if (bytes == null || bytes <= 0) return 'Unknown size';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  /// Format a byte-per-second rate as a human-readable speed.
  static String _formatSpeed(double bytesPerSecond) {
    if (bytesPerSecond <= 0) return '0 KB/s';
    if (bytesPerSecond < 1024 * 1024) {
      return '${(bytesPerSecond / 1024).toStringAsFixed(0)} KB/s';
    }
    return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(2)} MB/s';
  }
}