import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/main.dart';
import 'package:workout_app/screens/home_screen.dart';
import 'package:workout_app/services/api_key_service.dart';
import 'package:workout_app/services/local_store.dart';
import 'package:workout_app/state/session_state.dart';
import 'package:workout_app/theme/theme_controller.dart';
import 'package:workout_app/widgets/fitness_avatar.dart';
import 'package:workout_app/widgets/profile_settings_panel.dart';

/// Covers the complete Profile & Avatar system: saved vs draft profile state,
/// the frosted WT panel, persistence through the encrypted Hive CE store and
/// the behaviour of the surrounding Home screen.
void main() {
  setUp(() async {
    await LocalStore.instance.resetForTesting();
    await ApiKeyStore.instance.resetForTesting();
    SessionState.resetForTesting();
    ThemeController.mode.value = ThemeMode.dark;
    ThemeController.seed.value = ThemeController.palettes.first.seed;
    ThemeController.paletteName.value = ThemeController.palettes.first.name;
  });

  const toggleKey = Key('profile-avatar-toggle');
  const headerAvatarKey = Key('header-avatar');
  const homeAvatarKey = Key('home-avatar');
  const previewKey = Key('profile-avatar-preview');
  const nameFieldKey = Key('profile-name-field');
  const saveKey = Key('profile-save');
  const cancelKey = Key('profile-cancel');
  const maleKey = Key('profile-gender-male');
  const femaleKey = Key('profile-gender-female');

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const WorkoutTrackingApp());
    await tester.pumpAndSettle();
    expect(find.text('Choose your session'), findsOneWidget);
  }

  /// Registers a new user (username + gender are both mandatory) and lands on
  /// Home.
  Future<void> createNewUser(
    WidgetTester tester, {
    String name = 'Alex',
    FitnessAvatarGender gender = FitnessAvatarGender.male,
  }) async {
    await tester.tap(find.text('Continue as new user'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue as new user'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('name-field')), name);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('gender-${gender.name}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('name-next')));
    await tester.pumpAndSettle();
    expect(find.text('Exercise Catalog'), findsOneWidget);
  }

  Future<void> openPanel(WidgetTester tester) async {
    await tester.tap(find.byKey(toggleKey));
    await tester.pumpAndSettle();
    expect(find.text('Profile Settings'), findsOneWidget);
  }

  FitnessAvatarGender avatarGender(WidgetTester tester, Key key) =>
      tester.widget<FitnessAvatar>(find.byKey(key)).gender;

  /// The persisted session record written through the encrypted local store.
  Map<String, dynamic> storedSession() =>
      LocalStore.instance.readGlobalMap(LocalStore.sessionKey)!;

  String draftName(WidgetTester tester) => tester
      .widget<EditableText>(
        find.descendant(
          of: find.byKey(nameFieldKey),
          matching: find.byType(EditableText),
        ),
      )
      .controller
      .text;

  /// Current WT rotation in radians, read from the rendered transform.
  double currentRotation(WidgetTester tester) {
    final transformFinder = find.descendant(
      of: find.byType(AnimatedRotation),
      matching: find.byType(Transform),
    );
    final matrix = tester.widget<Transform>(transformFinder.first).transform;
    return math.atan2(matrix.storage[1], matrix.storage[0]);
  }

  // 1 -------------------------------------------------------------- registration
  testWidgets('male registration shows the male avatar everywhere', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester, name: 'Alex', gender: FitnessAvatarGender.male);

    // Header keeps the classic WT logo; the saved avatar + name show in the
    // greeting row.
    expect(
      find.descendant(
        of: find.byKey(headerAvatarKey),
        matching: find.text('WT'),
      ),
      findsOneWidget,
      reason: 'the old WT icon must stay on the Home header',
    );
    expect(avatarGender(tester, homeAvatarKey), FitnessAvatarGender.male);
    expect(
      find.descendant(
        of: find.byKey(homeAvatarKey),
        matching: find.byIcon(Icons.man),
      ),
      findsOneWidget,
      reason: 'male registration must show the male (Icons.man) avatar',
    );
    expect(find.text('WELCOME BACK, ALEX'), findsOneWidget);
    expect(SessionState.avatarId.value, 'male-man');

    // Opening the settings seeds the draft from the saved profile.
    await openPanel(tester);
    expect(avatarGender(tester, previewKey), FitnessAvatarGender.male);
    expect(draftName(tester), 'Alex');
  });

  // 2 -------------------------------------------------------------- registration
  testWidgets('female registration shows the female avatar everywhere', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(
      tester,
      name: 'Sam',
      gender: FitnessAvatarGender.female,
    );

    expect(avatarGender(tester, homeAvatarKey), FitnessAvatarGender.female);
    expect(
      find.descendant(
        of: find.byKey(homeAvatarKey),
        matching: find.byIcon(Icons.woman),
      ),
      findsOneWidget,
      reason: 'female registration must show the female avatar',
    );
    expect(find.text('WELCOME BACK, SAM'), findsOneWidget);
    expect(SessionState.avatarId.value, 'female-woman');

    await openPanel(tester);
    expect(avatarGender(tester, previewKey), FitnessAvatarGender.female);
    expect(draftName(tester), 'Sam');
  });

  // 3 ----------------------------------------------------------- gender switch
  testWidgets('switching gender in settings updates only the draft preview', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester, name: 'Alex', gender: FitnessAvatarGender.male);

    await openPanel(tester);
    await tester.tap(find.byKey(femaleKey));
    await tester.pumpAndSettle();

    // Draft + preview only.
    expect(avatarGender(tester, previewKey), FitnessAvatarGender.female);
    expect(SessionState.gender.value, FitnessAvatarGender.male);
    expect(SessionState.avatarId.value, 'male-man');
    expect(avatarGender(tester, homeAvatarKey), FitnessAvatarGender.male);
    expect(storedSession()['gender'], 'male');

    // Switching back restores the male preview (preview-only state).
    await tester.tap(find.byKey(maleKey));
    await tester.pumpAndSettle();
    expect(avatarGender(tester, previewKey), FitnessAvatarGender.male);

    // Persisting the switch updates every surface.
    await tester.tap(find.byKey(femaleKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(saveKey));
    await tester.pumpAndSettle();

    expect(SessionState.gender.value, FitnessAvatarGender.female);
    expect(SessionState.avatarId.value, 'female-woman');
    expect(storedSession()['gender'], 'female');
    expect(storedSession()['avatarId'], 'female-woman');
    expect(avatarGender(tester, homeAvatarKey), FitnessAvatarGender.female);
    expect(find.text('Profile Settings'), findsNothing);
  });

  // 4 --------------------------------------------------------- username editing
  testWidgets('editing the username only changes the draft profile', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester, name: 'Alex', gender: FitnessAvatarGender.male);

    await openPanel(tester);
    await tester.enterText(find.byKey(nameFieldKey), 'Jamie Renamed');
    await tester.pumpAndSettle();

    // Draft only: saved state, header and persisted record are untouched.
    expect(draftName(tester), 'Jamie Renamed');
    expect(SessionState.name, 'Alex');
    expect(find.text('WELCOME BACK, ALEX'), findsOneWidget);
    expect(storedSession()['name'], 'Alex');

    // Cancel drops the draft; reopening re-seeds it from the saved profile.
    await tester.tap(find.byKey(cancelKey));
    await tester.pumpAndSettle();
    await openPanel(tester);
    expect(draftName(tester), 'Alex');
  });

  // 5 -------------------------------------------------------- Save Changes
  testWidgets('Save Changes validates and persists through LocalStore', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester, name: 'Alex', gender: FitnessAvatarGender.male);

    await openPanel(tester);

    // Validation: Save stays disabled while the username is empty.
    await tester.enterText(find.byKey(nameFieldKey), '');
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.byKey(saveKey)).onPressed,
      isNull,
      reason: 'empty username must disable Save Changes',
    );

    await tester.enterText(find.byKey(nameFieldKey), 'Jamie');
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.byKey(saveKey)).onPressed,
      isNotNull,
    );

    await tester.tap(find.byKey(saveKey));
    await tester.pumpAndSettle();

    // Persisted through the existing encrypted Hive CE store.
    final stored = storedSession();
    expect(stored['name'], 'Jamie');
    expect(SessionState.name, 'Jamie');
    expect(find.text('WELCOME BACK, JAMIE'), findsOneWidget);

    // The panel closes only after the successful write.
    expect(find.text('Profile Settings'), findsNothing);
    expect(find.byKey(saveKey), findsNothing);

    // Saved profile survives a collapse/expand cycle.
    await openPanel(tester);
    expect(draftName(tester), 'Jamie');
  });

  // 6 --------------------------------------------------- Cancel / WT discard
  testWidgets('Cancel and tapping WT again both discard unsaved changes', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester, name: 'Alex', gender: FitnessAvatarGender.male);

    // Cancel discards.
    await openPanel(tester);
    await tester.enterText(find.byKey(nameFieldKey), 'Discarded One');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(femaleKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(cancelKey));
    await tester.pumpAndSettle();
    expect(SessionState.name, 'Alex');
    expect(SessionState.gender.value, FitnessAvatarGender.male);

    // WT toggle discards.
    await openPanel(tester);
    await tester.enterText(find.byKey(nameFieldKey), 'Discarded Two');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(toggleKey));
    await tester.pumpAndSettle();
    expect(find.text('Profile Settings'), findsNothing);

    // Reopening loads the last successfully saved profile.
    await openPanel(tester);
    expect(draftName(tester), 'Alex');
    expect(avatarGender(tester, previewKey), FitnessAvatarGender.male);
    expect(find.text('Discarded Two'), findsNothing);
  });

  // 7 ------------------------------------------------ bottom navigation discard
  testWidgets('switching bottom navigation tabs discards unsaved changes', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester, name: 'Alex', gender: FitnessAvatarGender.male);

    await openPanel(tester);
    await tester.enterText(find.byKey(nameFieldKey), 'Should Vanish');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(femaleKey));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(NavigationDestination, 'Plan'));
    await tester.pumpAndSettle();
    expect(find.text('Profile Settings'), findsNothing);

    await tester.tap(find.widgetWithText(NavigationDestination, 'Home'));
    await tester.pumpAndSettle();
    expect(find.text('Exercise Catalog'), findsOneWidget);
    expect(find.byKey(saveKey), findsNothing);

    // Nothing was persisted and the draft was rebuilt from the saved profile.
    expect(SessionState.name, 'Alex');
    expect(SessionState.gender.value, FitnessAvatarGender.male);
    expect(storedSession()['name'], 'Alex');
    await openPanel(tester);
    expect(draftName(tester), 'Alex');
    expect(avatarGender(tester, previewKey), FitnessAvatarGender.male);
  });

  // 8 ------------------------------------------------------- WT 360 animation
  testWidgets('tapping WT rotates the icon a full 360 degrees both ways', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester, name: 'Alex', gender: FitnessAvatarGender.male);

    final rotation = find.descendant(
      of: find.byKey(toggleKey),
      matching: find.byType(AnimatedRotation),
    );
    expect(rotation, findsOneWidget);
    expect(tester.widget<AnimatedRotation>(rotation).turns, 0);
    expect(currentRotation(tester), moreOrLessEquals(0, epsilon: 0.01));

    // Opening: turns 0 -> 1 (a full revolution), observed mid-flight.
    await tester.tap(find.byKey(toggleKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final mid = currentRotation(tester);
    expect(mid, greaterThan(0.05), reason: 'icon should be mid-rotation');
    expect(
      mid,
      lessThan(2 * math.pi),
      reason: 'rotation must not have completed yet',
    );
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedRotation>(rotation).turns, 1);

    // Collapsing winds it back to 0 so the next open animates again.
    await tester.tap(find.byKey(toggleKey));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedRotation>(rotation).turns, 0);
    expect(currentRotation(tester), moreOrLessEquals(0, epsilon: 0.01));
    expect(find.text('Profile Settings'), findsNothing);
  });

  // 9 ------------------------------------------------ frosted glass + visibility
  testWidgets('panel is frosted glass and leaves Home content visible', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester, name: 'Alex', gender: FitnessAvatarGender.male);
    await openPanel(tester);

    // Genuine frosted glass: real blur filter over the content behind it.
    expect(
      find.descendant(
        of: find.byType(ProfileSettingsPanel),
        matching: find.byType(BackdropFilter),
      ),
      findsOneWidget,
    );

    // Translucent surface at ~55% alpha (never opaque), rounded, peach border.
    final surface = tester.widget<Container>(
      find.descendant(
        of: find.byType(ProfileSettingsPanel),
        matching: find.byWidgetPredicate((widget) {
          if (widget is! Container || widget.decoration is! BoxDecoration) {
            return false;
          }
          final color = (widget.decoration as BoxDecoration).color;
          return color != null && (color.a - 0.55).abs() < 0.02;
        }),
      ),
    );
    final decoration = surface.decoration! as BoxDecoration;
    expect(decoration.color!.a, moreOrLessEquals(0.55, epsilon: 0.02));
    expect(decoration.color!.a, lessThan(1.0));
    expect(decoration.borderRadius, isNotNull);

    // Home content stays recognizable behind the panel: no dialog, no page
    // swap, no opaque replacement.
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('Exercise Catalog'), findsOneWidget);
    expect(
      find.text('Search exercises (e.g. Bench, Squat)...'),
      findsOneWidget,
      reason: 'search bar must stay visible behind the frosted panel',
    );
    expect(find.text('Profile Settings'), findsOneWidget);
    // The classic WT header icon remains visible while the panel is open.
    expect(
      find.descendant(
        of: find.byKey(headerAvatarKey),
        matching: find.text('WT'),
      ),
      findsOneWidget,
    );
  });

  // 10 ------------------------------------------------- small screen + keyboard
  testWidgets('panel fits a small phone and handles keyboard editing', (
    tester,
  ) async {
    // 360x640 logical pixels: a small Android phone.
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const WorkoutTrackingApp());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue as new user'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue as new user'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('name-field')), 'Alex');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gender-male')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('name-next')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(toggleKey));
    await tester.pumpAndSettle();

    // Keyboard input keeps the panel usable: no overflow (the test would
    // fail) and Save Changes stays on screen above the bottom navigation.
    await tester.showKeyboard(find.byKey(nameFieldKey));
    await tester.enterText(find.byKey(nameFieldKey), 'Small screen hero');
    await tester.pumpAndSettle();
    expect(draftName(tester), 'Small screen hero');
    expect(tester.takeException(), isNull);

    final saveBox = tester.getRect(find.byKey(saveKey));
    final navBox = tester.getRect(find.byType(NavigationBar));
    expect(saveBox.top, greaterThan(0));
    expect(saveBox.bottom, lessThan(navBox.top));

    // Gender row and preview remain reachable on the small screen.
    expect(find.byKey(femaleKey), findsOneWidget);
    expect(find.byKey(previewKey), findsOneWidget);

    await tester.tap(find.byKey(saveKey));
    await tester.pumpAndSettle();
    expect(SessionState.name, 'Small screen hero');
    expect(find.text('Profile Settings'), findsNothing);
  });

  // 11 -------------------------------------------------------- app restart
  testWidgets('app restart restores username, gender and avatar', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(
      tester,
      name: 'Alex',
      gender: FitnessAvatarGender.male,
    );

    await openPanel(tester);
    await tester.enterText(find.byKey(nameFieldKey), 'Jamie');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(femaleKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(saveKey));
    await tester.pumpAndSettle();
    expect(SessionState.avatarId.value, 'female-woman');

    // Simulated restart: drop every in-memory notifier, reload from the
    // encrypted store (exactly what main() does at boot), then boot a fresh
    // widget tree.
    SessionState.resetForTesting();
    await SessionState.ensureLoaded();

    expect(SessionState.name, 'Jamie');
    expect(SessionState.gender.value, FitnessAvatarGender.female);
    expect(SessionState.avatarId.value, 'female-woman');
    expect(SessionState.isSignedIn, isTrue);

    await tester.pumpWidget(const WorkoutTrackingApp());
    await tester.pumpAndSettle();

    expect(find.text('WELCOME BACK, JAMIE'), findsOneWidget);
    expect(avatarGender(tester, homeAvatarKey), FitnessAvatarGender.female);
    expect(
      find.descendant(
        of: find.byKey(homeAvatarKey),
        matching: find.byIcon(Icons.woman),
      ),
      findsOneWidget,
    );
    // The classic WT logo survived the restart on the header.
    expect(
      find.descendant(
        of: find.byKey(headerAvatarKey),
        matching: find.text('WT'),
      ),
      findsOneWidget,
    );
  });

  // 12 ------------------------------------------------------ avatar catalog
  testWidgets('profile settings offers the avatar catalog per gender and '
      'saves the pick', (tester) async {
    await pumpApp(tester);
    await createNewUser(tester, name: 'Alex', gender: FitnessAvatarGender.male);

    // Male registration: the picker offers the male avatar set only, with the
    // male default (Icons.man) selected.
    await openPanel(tester);
    expect(find.byKey(const Key('avatar-male-man')), findsOneWidget);
    expect(find.byKey(const Key('avatar-male-weights')), findsOneWidget);
    expect(find.byKey(const Key('avatar-male-martial')), findsOneWidget);
    expect(find.byKey(const Key('avatar-male-run')), findsOneWidget);
    expect(find.byKey(const Key('avatar-female-woman')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(previewKey),
        matching: find.byIcon(Icons.man),
      ),
      findsOneWidget,
    );

    // Choosing another avatar touches only the draft + preview.
    await tester.tap(find.byKey(const Key('avatar-male-martial')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(previewKey),
        matching: find.byIcon(Icons.sports_martial_arts),
      ),
      findsOneWidget,
      reason: 'preview must switch to the picked avatar immediately',
    );
    expect(SessionState.avatarId.value, 'male-man');
    expect(storedSession()['avatarId'], 'male-man');
    expect(
      find.descendant(
        of: find.byKey(homeAvatarKey),
        matching: find.byIcon(Icons.man),
      ),
      findsOneWidget,
      reason: 'Home must keep the saved avatar until Save Changes',
    );

    // Save Changes persists the pick and closes the panel.
    await tester.tap(find.byKey(saveKey));
    await tester.pumpAndSettle();
    expect(SessionState.avatarId.value, 'male-martial');
    expect(storedSession()['avatarId'], 'male-martial');
    expect(find.text('Profile Settings'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(homeAvatarKey),
        matching: find.byIcon(Icons.sports_martial_arts),
      ),
      findsOneWidget,
      reason: 'Home greeting shows the newly saved avatar',
    );

    // Switching gender swaps the picker to the female set and resets the
    // draft avatar to the female default.
    await openPanel(tester);
    await tester.tap(find.byKey(femaleKey));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('avatar-female-woman')), findsOneWidget);
    expect(find.byKey(const Key('avatar-female-yoga')), findsOneWidget);
    expect(find.byKey(const Key('avatar-female-gym')), findsOneWidget);
    expect(find.byKey(const Key('avatar-female-pool')), findsOneWidget);
    expect(find.byKey(const Key('avatar-male-man')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(previewKey),
        matching: find.byIcon(Icons.woman),
      ),
      findsOneWidget,
      reason: 'gender switch resets the draft to the gender default avatar',
    );

    // Cancel discards the gender + avatar draft: the saved profile survives.
    await tester.tap(find.byKey(cancelKey));
    await tester.pumpAndSettle();
    expect(SessionState.avatarId.value, 'male-martial');
    await openPanel(tester);
    expect(avatarGender(tester, previewKey), FitnessAvatarGender.male);
    expect(
      find.descendant(
        of: find.byKey(previewKey),
        matching: find.byIcon(Icons.sports_martial_arts),
      ),
      findsOneWidget,
      reason: 'reopening re-seeds the last saved avatar',
    );

    // The avatar choice survives a full app restart.
    SessionState.resetForTesting();
    await SessionState.ensureLoaded();
    expect(SessionState.avatarId.value, 'male-martial');
    expect(
      resolveAvatar(
        avatarId: SessionState.avatarId.value,
        gender: SessionState.gender.value,
      ).id,
      'male-martial',
    );
  });

  // 13 ------------------------------------------------ Home features intact
  testWidgets('Home features keep working around the profile panel', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester, name: 'Alex', gender: FitnessAvatarGender.male);

    // Open and close the panel first: it must not break the screen.
    await openPanel(tester);
    await tester.tap(find.byKey(cancelKey));
    await tester.pumpAndSettle();

    // Search still filters the catalog. The extra TUI settings card pushes
    // the exercise list slightly below the fold, so bring it into view first.
    await tester.scrollUntilVisible(
      find.text('Barbell Deadlift'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Barbell Deadlift'), findsOneWidget);
    expect(find.text('Incline Dumbbell Press'), findsOneWidget);

    // The Reminders & Acceptance section sits above the catalog now, so the
    // search bar scrolls out of view while bringing an exercise card on
    // screen. Bring it back before typing.
    await tester.scrollUntilVisible(
      find.byType(SearchBar),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(SearchBar), 'deadlift');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Barbell Deadlift'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Barbell Deadlift'), findsOneWidget);

    // Clear the query again before typing the no-match term.
    await tester.scrollUntilVisible(
      find.byType(SearchBar),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(SearchBar), 'zzzz');
    await tester.pumpAndSettle();
    expect(find.text('Barbell Deadlift'), findsNothing);

    await tester.tap(find.byTooltip('Reset filters'));
    await tester.pumpAndSettle();

    // Reset clears the query and returns the category chip to All.
    final searchBar = tester.widget<SearchBar>(find.byType(SearchBar));
    expect(searchBar.controller?.text, isEmpty);
    final allChip = tester.widget<FilterChip>(
      find.widgetWithText(FilterChip, 'ALL'),
    );
    expect(allChip.selected, isTrue);

    // Category chips still select.
    final chest = find.widgetWithText(FilterChip, 'CHEST');
    expect(chest, findsOneWidget);
    final chestChip = tester.widget<FilterChip>(chest);
    expect(chestChip.onSelected, isNotNull);

    // Theme toggle still works after using the panel.
    await tester.tap(find.byTooltip('Switch to light mode'));
    await tester.pumpAndSettle();
    expect(ThemeController.mode.value, ThemeMode.light);
  });
}
