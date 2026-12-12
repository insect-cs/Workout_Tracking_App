import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/local_store.dart';

/// User preference for whether local AI models auto-update.
///
/// Persisted through the existing encrypted Hive CE [LocalStore] under its own
/// key, mirroring the [NavigationPreferences] pattern. Updating [autoUpdate]
/// notifies listeners immediately so the screen can react in the same frame.
abstract final class LocalModelPreferences {
  /// Hive CE key, scoped to the active session by [LocalStore].
  static const String storeKey = 'workout_app.local_model_preferences.v1';

  /// Current auto-update setting; defaults to true until a saved choice is
  /// restored.
  static final ValueNotifier<bool> autoUpdate = _PersistedAutoUpdate();

  static bool _suppressPersist = false;

  /// Restores the saved auto-update choice (or true on a fresh install) and
  /// starts persisting future changes.
  static Future<void> ensureLoaded() async {
    await LocalStore.instance.ensureLoaded();
    final saved = LocalStore.instance.readBool(storeKey);
    if (saved == null) return;
    _suppressPersist = true;
    try {
      autoUpdate.value = saved;
    } finally {
      _suppressPersist = false;
    }
  }

  /// Applies [next] immediately; the notifier mirrors it to Hive CE.
  static void setAutoUpdate(bool next) {
    autoUpdate.value = next;
  }

  static void _persist() {
    if (_suppressPersist) return;
    unawaited(LocalStore.instance.write(storeKey, autoUpdate.value));
  }

  /// Test helper: returns to the default without touching persisted data.
  static void resetForTesting() {
    _suppressPersist = true;
    autoUpdate.value = true;
    _suppressPersist = false;
  }
}

/// Notifier that mirrors every change to the encrypted local store, including
/// direct `autoUpdate.value = ...` assignments.
class _PersistedAutoUpdate extends ValueNotifier<bool> {
  _PersistedAutoUpdate() : super(true);

  @override
  set value(bool next) {
    if (value == next) return;
    super.value = next;
    LocalModelPreferences._persist();
  }
}
