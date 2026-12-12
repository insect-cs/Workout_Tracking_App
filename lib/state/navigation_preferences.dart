import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/local_store.dart';

/// Available bottom-navigation presentations.
///
/// [defaultStyle] is the familiar labelled bar with the custom animated glyphs.
/// [minimal] is a compact, icon-only bar that keeps every destination but drops
/// the labels and the per-destination animations.
enum NavigationStyle {
  defaultStyle('default', 'Default'),
  minimal('minimal', 'Minimal');

  const NavigationStyle(this.storageValue, this.label);

  /// Value written to Hive CE; stable so a future rename cannot break saves.
  final String storageValue;

  /// User-facing name shown in Profile Settings.
  final String label;

  bool get isDefault => this == NavigationStyle.defaultStyle;
  bool get isMinimal => this == NavigationStyle.minimal;

  /// Unknown, missing or legacy values resolve to Default, so an existing
  /// install keeps the navigation it already has until a new style is picked.
  static NavigationStyle fromStorage(Object? value) {
    if (value is String) {
      final normalized = value.toLowerCase();
      for (final style in NavigationStyle.values) {
        if (style.storageValue.toLowerCase() == normalized ||
            style.name.toLowerCase() == normalized ||
            style.label.toLowerCase() == normalized) {
          return style;
        }
      }
    }
    return NavigationStyle.defaultStyle;
  }
}

/// App-wide bottom-navigation style, persisted through the existing encrypted
/// Hive CE [LocalStore].
///
/// This is deliberately separate from profile data: the style is written under
/// its own key and never becomes part of the saved profile or the session
/// record. Updating [style] notifies listeners immediately, so the shell can
/// switch bars in the same frame without a restart.
abstract final class NavigationPreferences {
  /// Hive CE key, scoped to the active session by [LocalStore].
  static const String storeKey = 'workout_app.navigation_preferences.v1';

  /// Current style; [NavigationStyle.defaultStyle] until a saved choice is
  /// restored.
  static final ValueNotifier<NavigationStyle> style =
      _PersistedNavigationStyle();

  static bool _suppressPersist = false;

  static bool get isDefault => style.value.isDefault;
  static bool get isMinimal => style.value.isMinimal;

  /// Restores the saved style (or Default on an older install) and starts
  /// persisting future changes.
  static Future<void> ensureLoaded() async {
    await LocalStore.instance.ensureLoaded();
    final saved = LocalStore.instance.readMap(storeKey);
    final raw = saved == null ? LocalStore.instance.readString(storeKey) : null;
    if (saved == null && raw == null) return;

    _suppressPersist = true;
    try {
      style.value = saved == null
          ? NavigationStyle.fromStorage(raw)
          : NavigationStyle.fromStorage(saved['style']);
    } finally {
      _suppressPersist = false;
    }
  }

  /// Re-reads the active session's style without leaking the previous
  /// session's value into the new namespace while the notifier is changing.
  static Future<void> reload() async {
    _suppressPersist = true;
    style.value = NavigationStyle.defaultStyle;
    try {
      await ensureLoaded();
    } finally {
      _suppressPersist = false;
    }
  }

  /// Applies [next] immediately; the notifier mirrors it to Hive CE.
  static void setStyle(NavigationStyle next) {
    style.value = next;
  }

  static void _persist() {
    if (_suppressPersist) return;
    unawaited(
      LocalStore.instance.write(storeKey, {'style': style.value.storageValue}),
    );
  }

  /// Test helper: returns to Default without touching persisted data.
  static void resetForTesting() {
    _suppressPersist = true;
    style.value = NavigationStyle.defaultStyle;
    _suppressPersist = false;
  }
}

/// Notifier that mirrors every change to the encrypted local store, including
/// direct `style.value = ...` assignments.
class _PersistedNavigationStyle extends ValueNotifier<NavigationStyle> {
  _PersistedNavigationStyle() : super(NavigationStyle.defaultStyle);

  @override
  set value(NavigationStyle next) {
    if (value == next) return;
    super.value = next;
    NavigationPreferences._persist();
  }
}
