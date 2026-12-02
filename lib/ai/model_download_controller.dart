import 'package:flutter/foundation.dart';

import 'local_model_service.dart';

/// Signature of the pluggable model-download function (defaults to the
/// top-level [downloadModel]; tests inject fakes).
typedef DownloadFn = Future<String?> Function({
  required GemmaModel model,
  required String downloadUrl,
  required OnDownloadProgress? onProgress,
  CancelToken? cancelToken,
  String? hfToken,
});

/// Owns model downloads independently of any screen.
///
/// The transfer keeps running and reporting progress while the user
/// navigates elsewhere, and a finished download is registered as installed
/// even when no screen is mounted to observe it. Screens attach as
/// [ChangeNotifier] listeners while visible and simply re-attach when they
/// come back, so mid-download navigation never loses state.
class ModelDownloadController extends ChangeNotifier {
  ModelDownloadController({DownloadFn? downloadFn, DateTime Function()? now})
    : _downloadFn = downloadFn ?? downloadModel,
      _now = now ?? DateTime.now;

  /// App-wide instance the local model screen uses by default.
  static final ModelDownloadController instance = ModelDownloadController();

  final DownloadFn _downloadFn;
  final DateTime Function() _now;

  bool _isDownloading = false;
  GemmaModel? _modelId;
  String? _fileName;
  int? _totalBytes;
  int _bytesReceived = 0;
  double _fraction = 0.0;
  double _speedBps = 0.0;
  String? _error;
  CancelToken? _cancelToken;
  DateTime _startedAt = DateTime(0);

  /// Whether a transfer is currently running.
  bool get isDownloading => _isDownloading;

  /// The catalog model being downloaded, if any.
  GemmaModel? get modelId => _modelId;

  /// File name derived from the download URL.
  String? get fileName => _fileName;

  /// Completion fraction in the range `[0, 1]`.
  double get fraction => _fraction;

  /// Percentage in `0..100`, ready for display.
  double get percent => (_fraction * 100).clamp(0.0, 100.0);

  /// Payload bytes received so far.
  int get bytesReceived => _bytesReceived;

  /// Total expected payload size in bytes, or null when unknown.
  int? get totalBytes => _totalBytes;

  /// Current network speed in bytes per second.
  double get speedBps => _speedBps;

  /// Last failure message, or null. Cleared when a new download starts.
  String? get error => _error;

  /// Starts downloading [entry]. No-op while another download is running.
  Future<void> download(GemmaModelCatalogEntry entry, {String? hfToken}) async {
    if (_isDownloading) return;

    final token = CancelToken();
    _cancelToken = token;
    _isDownloading = true;
    _modelId = entry.id;
    _fileName = Uri.parse(entry.downloadUrl).pathSegments.last;
    _totalBytes = null;
    _bytesReceived = 0;
    _fraction = 0.0;
    _speedBps = 0.0;
    _error = null;
    _startedAt = _now();
    notifyListeners();

    try {
      final path = await _downloadFn(
        model: entry.id,
        downloadUrl: entry.downloadUrl,
        hfToken: hfToken,
        cancelToken: token,
        onProgress: (DownloadProgress progress) {
          if (token.isCancelled) return;
          final elapsedSeconds =
              _now().difference(_startedAt).inMilliseconds / 1000;
          _fraction = progress.fraction.clamp(0.0, 1.0);
          _bytesReceived = progress.bytesReceived;
          _totalBytes = progress.totalBytes;
          _speedBps = elapsedSeconds > 0
              ? progress.bytesReceived / elapsedSeconds
              : 0.0;
          notifyListeners();
        },
      );

      if (path == null || token.isCancelled) {
        _clearProgress();
        return;
      }

      // Register the finished model here - not in a screen - so the install
      // is recorded even if the user navigated away mid-download.
      final service = LocalModelService.instance;
      await service.initialize();
      await service.saveInstalledModel(
        InstalledModel(
          id: entry.id,
          path: path,
          sizeMb: entry.minRamMb,
          version: '1.0.0',
        ),
      );
      _clearProgress();
    } catch (error) {
      if (token.isCancelled) {
        _clearProgress();
        return;
      }
      _isDownloading = false;
      _modelId = null;
      _error = error.toString();
      notifyListeners();
    }
  }

  /// Cancels the in-flight download, if any. The transfer stops at the next
  /// chunk boundary and no partial state is registered.
  void cancel() {
    if (!_isDownloading) return;
    _cancelToken?.cancel();
  }

  void _clearProgress() {
    _isDownloading = false;
    _modelId = null;
    _fileName = null;
    _totalBytes = null;
    _bytesReceived = 0;
    _fraction = 0.0;
    _speedBps = 0.0;
    _cancelToken = null;
    notifyListeners();
  }
}
