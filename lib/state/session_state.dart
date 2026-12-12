import 'package:flutter/foundation.dart';

import '../agent/agent_history_store.dart';
import '../agent/tui_execution.dart';
import '../services/api_key_service.dart';
import '../services/local_store.dart';
import '../theme/theme_controller.dart';
import '../widgets/fitness_avatar.dart';
import 'diet_state.dart';
import 'guest_seed.dart';
import 'navigation_preferences.dart';
import 'workout_state.dart';

enum SessionKind { guest, newUser }

/// Immutable profile snapshot: the persisted username, gender and avatar id.
///
/// Two instances exist at runtime: the **saved** profile
/// ([SessionState.savedProfile]) and the **draft** the profile settings panel
/// edits before *Save Changes* is pressed.
@immutable
class ProfileData {
  const ProfileData({
    required this.name,
    required this.gender,
    this.avatarId = '',
  });

  /// Empty draft used before the panel is seeded from the saved profile.
  static const ProfileData empty = ProfileData(name: '', gender: null);

  final String name;
  final FitnessAvatarGender? gender;

  /// Selected avatar catalog id; empty means "the gender's default avatar".
  /// Use [avatar] to resolve it against [gender].
  final String avatarId;

  /// Concrete avatar style for this profile (falls back to the gender
  /// default for empty, unknown or legacy ids).
  FitnessAvatarOption get avatar =>
      resolveAvatar(avatarId: avatarId, gender: gender);

  @override
  bool operator ==(Object other) =>
      other is ProfileData &&
      other.name == name &&
      other.gender == gender &&
      other.avatarId == avatarId;

  @override
  int get hashCode => Object.hash(name, gender, avatarId);

  @override
  String toString() =>
      'ProfileData(name: $name, gender: $gender, avatarId: $avatarId)';
}

String _storageName(SessionKind kind) => kind == SessionKind.guest
    ? LocalStore.guestNamespace
    : LocalStore.newUserNamespace;

SessionKind? _kindFromStorage(Object? value) {
  if (value == LocalStore.guestNamespace) return SessionKind.guest;
  if (value == LocalStore.newUserNamespace) return SessionKind.newUser;
  return null;
}

/// Enforces the app's single-user rule.
///
/// Exactly one session may exist on the device. A signed-out session remains
/// on disk (so the login screen can offer to delete it), and only after it is
/// deleted can a different guest or new-user session be created.
abstract final class SessionState {
  static final ValueNotifier<SessionKind?> kind = ValueNotifier<SessionKind?>(
    null,
  );
  static final ValueNotifier<bool> signedIn = ValueNotifier<bool>(false);

  /// Name chosen by a new user. Stored with the session so it survives a
  /// sign-out and a full app restart.
  static final ValueNotifier<String> displayName = ValueNotifier<String>('');

  /// Gender chosen by a new user via the avatar onboarding step. Null for
  /// guest sessions and before the user picks one.
  static final ValueNotifier<FitnessAvatarGender?> gender =
      ValueNotifier<FitnessAvatarGender?>(null);

  /// Avatar catalog id chosen in profile settings (empty = the gender's
  /// default avatar). Persisted with the session so it survives a restart.
  static final ValueNotifier<String> avatarId = ValueNotifier<String>('');

  /// The persisted profile. The settings panel seeds its draft from this and
  /// an app restart restores it from the encrypted session record.
  static ProfileData get savedProfile => ProfileData(
    name: displayName.value,
    gender: gender.value,
    avatarId: avatarId.value,
  );

  static Map<String, dynamic>? _session;

  static bool get hasSession => _session != null;
  static bool get isSignedIn => signedIn.value;
  static bool get canSignIn => _session == null;

  /// Display name for the signed-in profile, or an empty string for guests.
  static String get name => displayName.value;

  static Future<void> ensureLoaded() async {
    await LocalStore.instance.ensureLoaded();
    _session = LocalStore.instance.readGlobalMap(LocalStore.sessionKey);
    final restored = _kindFromStorage(_session?['kind']);
    LocalStore.instance.setNamespace(
      restored == null ? LocalStore.guestNamespace : _storageName(restored),
    );
    kind.value = restored;
    signedIn.value = _session?['signedIn'] == true;
    // The stored profile (username + gender + derived avatar) is restored for
    // every session kind so an app restart always shows the saved profile.
    displayName.value = _session?['name'] as String? ?? '';
    FitnessAvatarGender? restoredGender;
    final genderName = _session?['gender'] as String? ?? '';
    for (final candidate in FitnessAvatarGender.values) {
      if (candidate.name == genderName) {
        restoredGender = candidate;
        break;
      }
    }
    gender.value = restoredGender;
    avatarId.value = _session?['avatarId'] as String? ?? '';
    // Navigation style is a separate preference in the same encrypted store;
    // restoring it here keeps "Default for existing users" true on first boot
    // and restores the saved choice on every restart.
    await NavigationPreferences.reload();
  }

  /// Creates the only allowed session. Returns false if one already exists.
  /// [name] is the display name entered by a new user on the welcome page and
  /// [gender] is the avatar gender picked on the same step.
  static Future<bool> signIn(
    SessionKind selected, {
    String? name,
    FitnessAvatarGender? gender,
  }) async {
    if (_session != null) return false;

    // Login's palette choice belongs to the newly created session. Session
    // reloading starts from defaults and reads the fresh namespace, so carry
    // the currently selected palette across and reapply it afterwards.
    final currentMode = ThemeController.mode.value;
    final currentSeed = ThemeController.seed.value;
    final currentPaletteName = ThemeController.paletteName.value;

    final namespace = _storageName(selected);
    final otherNamespace = selected == SessionKind.guest
        ? LocalStore.newUserNamespace
        : LocalStore.guestNamespace;

    // Only one profile's data may exist at a time.
    await LocalStore.instance.deleteNamespace(otherNamespace);
    if (selected == SessionKind.newUser) {
      await LocalStore.instance.deleteNamespace(namespace);
      await ApiKeyStore.instance.clear();
    }

    LocalStore.instance.setNamespace(namespace);
    if (selected == SessionKind.guest) {
      await GuestSeed.ensureSeeded();
    }
    await _reloadAppState(selected);

    if (selected == SessionKind.newUser) {
      ThemeController.mode.value = currentMode;
      ThemeController.seed.value = currentSeed;
      ThemeController.paletteName.value = currentPaletteName;
      await ThemeController.persistCurrent();
    }

    final storedName = selected == SessionKind.newUser
        ? (name?.trim() ?? '')
        : '';
    final storedGender = selected == SessionKind.newUser ? gender : null;
    // Registration only picks a gender, so the stored avatar is that gender's
    // default style; it can be changed later in profile settings.
    final storedAvatarId = storedGender == null
        ? ''
        : defaultAvatarFor(storedGender).id;
    _session = {
      'kind': namespace,
      'signedIn': true,
      'name': storedName,
      'gender': storedGender?.name ?? '',
      'avatarId': storedAvatarId,
      'createdAt': DateTime.now().toIso8601String(),
    };
    await LocalStore.instance.writeGlobal(LocalStore.sessionKey, _session);
    kind.value = selected;
    displayName.value = storedName;
    SessionState.gender.value = storedGender;
    avatarId.value = storedAvatarId;
    signedIn.value = true;
    await LocalStore.instance.flush();
    return true;
  }

  /// Persists an edited profile (display name + avatar gender + avatar id)
  /// chosen in the Home profile settings panel through the encrypted Hive CE
  /// [LocalStore].
  ///
  /// Returns `true` only when the write really landed: the in-memory notifiers
  /// are updated *after* a verified persist, so callers can keep the settings
  /// panel open when persistence fails.
  static Future<bool> updateProfile({
    String? name,
    FitnessAvatarGender? gender,
    String? avatarId,
  }) async {
    final nextName = (name ?? displayName.value).trim();
    final nextGender = gender ?? SessionState.gender.value;
    // Normalise the avatar against the final gender so a stale or mismatched
    // id can never be written (unknown ids resolve to the gender default).
    final nextAvatarId = avatarId ?? SessionState.avatarId.value;
    final resolvedAvatarId = resolveAvatar(
      avatarId: nextAvatarId,
      gender: nextGender,
    ).id;
    if (_session != null) {
      try {
        _session = {
          ..._session!,
          'name': nextName,
          'gender': nextGender?.name ?? '',
          'avatarId': nextGender == null ? '' : resolvedAvatarId,
        };
        await LocalStore.instance.writeGlobal(LocalStore.sessionKey, _session);
        await LocalStore.instance.flush();
        // Read the record back so a silently failed write never counts as a
        // successful save.
        final stored = LocalStore.instance.readGlobalMap(LocalStore.sessionKey);
        if (stored?['name'] != nextName ||
            stored?['gender'] != (nextGender?.name ?? '') ||
            stored?['avatarId'] !=
                (nextGender == null ? '' : resolvedAvatarId)) {
          debugPrint('[SessionState] profile update did not persist');
          return false;
        }
      } catch (error) {
        debugPrint('[SessionState] profile update failed: $error');
        return false;
      }
    }
    displayName.value = nextName;
    SessionState.gender.value = nextGender;
    SessionState.avatarId.value = nextGender == null ? '' : resolvedAvatarId;
    return true;
  }

  /// Keeps the session on disk but returns the app to the login gate.
  static Future<void> signOut() async {
    if (_session == null) return;
    _session = {..._session!, 'signedIn': false};
    await LocalStore.instance.writeGlobal(LocalStore.sessionKey, _session);
    signedIn.value = false;
    await LocalStore.instance.flush();
  }

  /// Reopens the saved session after a sign-out without deleting any data and
  /// without creating a new guest/new-user profile. Returns false when there is
  /// no valid saved session to restore.
  static Future<bool> resumeSession() async {
    final saved = _session;
    if (saved == null || signedIn.value) return false;
    final restored = _kindFromStorage(saved['kind']);
    if (restored == null) return false;

    LocalStore.instance.setNamespace(_storageName(restored));
    await _reloadAppState(restored);

    final restoredName = saved['name'] as String? ?? '';
    FitnessAvatarGender? restoredGender;
    final genderName = saved['gender'] as String? ?? '';
    for (final candidate in FitnessAvatarGender.values) {
      if (candidate.name == genderName) {
        restoredGender = candidate;
        break;
      }
    }
    _session = {...saved, 'signedIn': true};
    await LocalStore.instance.writeGlobal(LocalStore.sessionKey, _session);
    kind.value = restored;
    displayName.value = restoredName;
    gender.value = restoredGender;
    avatarId.value = saved['avatarId'] as String? ?? '';
    signedIn.value = true;
    await LocalStore.instance.flush();
    return true;
  }

  /// Permanently removes the only session and all of its local data.
  static Future<void> deleteSession() async {
    if (_session == null) return;
    // Drop the active session first so the UI immediately returns to the
    // login gate; the data cleanup below can take longer (Hive/secure storage).
    _session = null;
    kind.value = null;
    displayName.value = '';
    gender.value = null;
    avatarId.value = '';
    signedIn.value = false;
    LocalStore.instance.setNamespace(LocalStore.guestNamespace);

    await LocalStore.instance.deleteNamespace(LocalStore.guestNamespace);
    await LocalStore.instance.deleteNamespace(LocalStore.newUserNamespace);
    await ApiKeyStore.instance.clear();
    // The agent chat and TUI logs live in their own Hive boxes, outside the
    // session-namespaced LocalStore. Wipe them explicitly so a new user never
    // inherits the deleted user's conversation or tool-execution history.
    await AgentHistoryStore.instance.clear();
    await TuiExecutionMonitor.instance.clear();
    await LocalStore.instance.deleteGlobal(LocalStore.sessionKey);
    await LocalStore.instance.flush();
  }

  static Future<void> _reloadAppState(SessionKind selected) async {
    await Future.wait([
      WorkoutState.instance.reload(withDemoData: selected == SessionKind.guest),
      DietState.instance.reload(),
      ThemeController.reload(),
      NavigationPreferences.reload(),
      ApiKeyStore.instance.ensureLoaded(),
    ]);
  }

  /// Test helper: clears notifiers without touching persisted data.
  static void resetForTesting() {
    _session = null;
    kind.value = null;
    displayName.value = '';
    gender.value = null;
    avatarId.value = '';
    signedIn.value = false;
    LocalStore.instance.setNamespace(LocalStore.guestNamespace);
    NavigationPreferences.resetForTesting();
  }
}
