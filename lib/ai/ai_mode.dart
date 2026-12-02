import 'dart:async';

import 'package:flutter/foundation.dart'
    show ChangeNotifier, kIsWeb, visibleForTesting;

import '../services/api_key_service.dart';
import '../services/local_store.dart';
import 'local_model_service.dart';

/// The AI mode an app feature uses to generate text.
enum AiMode { api, local }

/// Raised when a user asks for a mode that the current device cannot use.
///
/// The UI shows this message and keeps the genuinely active mode untouched;
/// no silent fallback to another mode is ever performed.
class AiModeUnavailable implements Exception {
  const AiModeUnavailable(this.mode, this.message);

  final AiMode mode;
  final String message;

  @override
  String toString() => message;
}

/// Persisted, app-wide source of truth for the active AI mode.
///
/// Every selector (Agent chat, Local Model screen) and every generator reads
/// this single controller. Selecting a mode validates its prerequisites,
/// persists it under `workout_app.ai_mode.v1` and notifies listeners so badges
/// and chips across the app show the genuinely active mode.
class AiModeController with ChangeNotifier {
  AiModeController._();

  static final AiModeController instance = AiModeController._();

  /// Key used in [LocalStore] to persist the active AI mode.
  static const String _key = 'workout_app.ai_mode.v1';

  /// The currently active AI mode.
  AiMode _mode = AiMode.api;

  AiMode get mode => _mode;

  /// Low-level assignment used by internal sync code and tests.
  ///
  /// Direct assignments are persisted too, so no UI can change the mode
  /// without it surviving a restart. Use [requestMode] for user selections.
  set mode(AiMode value) {
    if (_mode == value) return;
    _mode = value;
    unawaited(saveMode());
    notifyListeners();
  }

  /// Ensures the persisted mode is loaded from [LocalStore].
  /// Must be called once at app startup (e.g. in [main.dart]).
  Future<void> ensureLoaded() async {
    final raw = LocalStore.instance.readString(_key);
    if (raw != null) {
      final detected = raw == 'local' ? AiMode.local : AiMode.api;
      if (_mode != detected) mode = detected;
    }
  }

  /// Persists the current mode to [LocalStore].
  Future<void> saveMode() async {
    await LocalStore.instance.write(
      _key,
      _mode == AiMode.api ? 'api' : 'local',
    );
  }

  /// Human-readable blocker for [target], or null when the mode can be used.
  Future<String?> availabilityProblem(AiMode target) async {
    if (target == AiMode.api) {
      await ApiKeyStore.instance.ensureLoaded();
      if (!ApiKeyStore.instance.hasActiveKey) {
        return 'No validated API key is active. Add one in Keys before '
            'selecting API mode.';
      }
      return null;
    }
    if (kIsWeb) {
      return 'Local model inference is not available on web.';
    }
    await LocalStore.instance.ensureLoaded();
    if (!LocalModelService.instance.hasInstalledModel) {
      return 'No local model is installed. Download or import one in Local '
          'AI settings before selecting Local mode.';
    }
    return null;
  }

  /// Applies a user-selected mode globally after checking its prerequisites.
  ///
  /// Throws [AiModeUnavailable] without changing the active mode when the
  /// prerequisite is missing, so the UI can show the real error instead of
  /// pretending that a switch happened.
  Future<void> requestMode(AiMode target) async {
    final problem = await availabilityProblem(target);
    if (problem != null) throw AiModeUnavailable(target, problem);
    if (_mode == target) {
      await saveMode();
      return;
    }
    mode = target;
  }

  @visibleForTesting
  void resetForTesting() {
    _mode = AiMode.api;
    notifyListeners();
  }
}
