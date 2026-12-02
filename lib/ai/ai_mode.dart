import 'package:flutter/foundation.dart';

import '../services/local_store.dart';

/// The AI mode an app feature uses to generate text.
enum AiMode { api, local }

/// Persisted controller for the active AI mode.
///
/// Reads/Writes the current mode to [LocalStore] under the key
/// `workout_app.ai_mode.v1`. Defaults to [AiMode.api] on first access.
///
/// Uses [ChangeNotifier] so UI can listen for mode changes.
class AiModeController with ChangeNotifier {
  AiModeController._();

  static final AiModeController instance = AiModeController._();

  /// Key used in [LocalStore] to persist the active AI mode.
  static const String _key = 'workout_app.ai_mode.v1';

  /// The currently active AI mode.
  AiMode _mode = AiMode.api;

  AiMode get mode => _mode;

  set mode(AiMode m) {
    _mode = m;
    notifyListeners();
  }

  /// Ensures the persisted mode is loaded from [LocalStore].
  /// Must be called once at app startup (e.g. in [main.dart]).
  Future<void> ensureLoaded() async {
    final raw = LocalStore.instance.readString(_key);
    if (raw != null) {
      // Detect mode from stored string: 'api' or 'local'
      final detected = raw == 'api' ? AiMode.api : AiMode.local;
      if (_mode != detected) {
        mode = detected;
      }
    }
  }

  /// Persists the current mode to [LocalStore].
  Future<void> saveMode() async {
    await LocalStore.instance.write(
      _key,
      _mode == AiMode.api ? 'api' : 'local',
    );
  }
}
