import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/agent/agent_history_store.dart';
import 'package:workout_app/agent/tui_execution.dart';
import 'package:workout_app/main.dart';
import 'package:workout_app/services/api_key_service.dart';
import 'package:workout_app/services/local_store.dart';
import 'package:workout_app/state/navigation_preferences.dart';
import 'package:workout_app/state/session_state.dart';
import 'package:workout_app/theme/nav_animations.dart';
import 'package:workout_app/theme/theme_controller.dart';
import 'package:workout_app/widgets/profile_settings_panel.dart';

/// Covers the Customisation section of Profile Settings: the two navigation
/// styles, immediate application, encrypted Hive CE persistence and the
/// guarantee that profile/session data is left untouched.
void main() {
  setUp(() async {
    await AgentHistoryStore.instance.resetForTesting();
    await TuiExecutionMonitor.instance.resetForTesting();
    await LocalStore.instance.resetForTesting();
    await ApiKeyStore.instance.resetForTesting();
    SessionState.resetForTesting();
    ThemeController.mode.value = ThemeMode.dark;
    ThemeController.seed.value = ThemeController.palettes.first.seed;
    ThemeController.paletteName.value = ThemeController.palettes.first.name;
    await NavigationPreferences.reload();
  });

  const toggleKey = Key('profile-avatar-toggle');
  const nameFieldKey = Key('profile-name-field');

  Map<String, dynamic>? storedPreference() =>
      LocalStore.instance.readMap(NavigationPreferences.storeKey);

  Map<String, dynamic> storedSession() =>
      LocalStore.instance.readGlobalMap(LocalStore.sessionKey)!;

  bool selectedStyleOption(WidgetTester tester, String style) => tester
      .widget<NavigationStyleOption>(
        find.ancestor(
          of: find.byKey(Key('customisation-nav-$style')),
          matching: find.byType(NavigationStyleOption),
        ),
      )
      .selected;

  Container circleContainer(WidgetTester tester, String name) {
    final destination = find.byKey(Key('nav-circle-$name'));
    return tester
        .widgetList<Container>(
          find.ancestor(of: destination, matching: find.byType(Container)),
        )
        .firstWhere(
          (container) =>
              container.decoration is BoxDecoration &&
              (container.decoration as BoxDecoration).shape == BoxShape.circle,
        );
  }

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const WorkoutTrackingApp());
    await tester.pumpAndSettle();
  }

  Future<void> createNewUser(WidgetTester tester) async {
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
  }

  Future<void> openPanel(WidgetTester tester) async {
    await tester.tap(find.byKey(toggleKey));
    await tester.pumpAndSettle();
    expect(find.text('Profile Settings'), findsOneWidget);
  }

  test(
    'existing installs and unknown stored values resolve to Default',
    () async {
      expect(storedPreference(), isNull);
      expect(NavigationPreferences.style.value, NavigationStyle.defaultStyle);
      expect(NavigationPreferences.isDefault, isTrue);

      await LocalStore.instance.write(NavigationPreferences.storeKey, {
        'style': 'something-old',
      });
      await NavigationPreferences.reload();
      expect(NavigationPreferences.style.value, NavigationStyle.defaultStyle);
    },
  );

  test(
    'style is written to Hive CE immediately and restored on reload',
    () async {
      NavigationPreferences.setStyle(NavigationStyle.minimal);
      // LocalStore mirrors the write in memory on the next microtask.
      await Future<void>.value();

      expect(NavigationPreferences.style.value, NavigationStyle.minimal);
      expect(NavigationPreferences.isMinimal, isTrue);
      expect(storedPreference(), {'style': 'minimal'});

      // A fresh boot (or a new session namespace) must restore the choice.
      NavigationPreferences.resetForTesting();
      expect(NavigationPreferences.style.value, NavigationStyle.defaultStyle);
      await NavigationPreferences.reload();
      expect(NavigationPreferences.style.value, NavigationStyle.minimal);

      NavigationPreferences.setStyle(NavigationStyle.defaultStyle);
      await Future<void>.value();
      expect(storedPreference(), {'style': 'default'});
    },
  );

  testWidgets('Customisation applies immediately without touching the profile '
      'draft or session record', (tester) async {
    await pumpApp(tester);
    await createNewUser(tester);
    final sessionBefore = storedSession();

    expect(NavigationPreferences.isDefault, isTrue);
    expect(find.byType(AnimatedNavIcon), findsWidgets);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.widgetWithText(NavigationDestination, 'Home'), findsOneWidget);
    expect(find.widgetWithText(NavigationDestination, 'Pose'), findsOneWidget);

    await openPanel(tester);
    expect(find.text('CUSTOMISATION'), findsOneWidget);
    expect(find.text('Default'), findsOneWidget);
    expect(find.text('Minimal'), findsOneWidget);
    expect(selectedStyleOption(tester, 'default'), isTrue);

    await tester.tap(find.byKey(const Key('nav-style-minimal')));
    await tester.pumpAndSettle();

    // The bar changes in the same frame: no restart, no route rebuild.
    expect(NavigationPreferences.style.value, NavigationStyle.minimal);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(NavigationDestination), findsNothing);

    // Compact circular dock keeps every destination and its original icon.
    final dock = find.byKey(const Key('circular-navigation'));
    expect(dock, findsOneWidget);
    for (final name in [
      'home',
      'plan',
      'calories',
      'generate',
      'saved',
      'logger',
      'pose',
    ]) {
      expect(find.byKey(Key('nav-circle-$name')), findsOneWidget);
    }
    expect(find.byType(AnimatedNavIcon), findsNWidgets(7));
    expect(
      find.descendant(
        of: dock,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).shape == BoxShape.circle,
        ),
      ),
      findsNWidgets(7),
    );
    for (final label in [
      'Home',
      'Plan',
      'Calories',
      'Generate',
      'Saved',
      'Logger',
      'Pose',
    ]) {
      // The Minimal dock itself must stay label-free. Other Home content may
      // legitimately contain the same words (for example a "Calories" grade
      // row in Reminders & Acceptance), so scope the check to the dock.
      expect(
        find.descendant(of: dock, matching: find.text(label)),
        findsNothing,
      );
    }

    // Compact floating pill: a themed translucent shell around circular icons.
    final scheme = Theme.of(tester.element(dock)).colorScheme;
    final dockDecoration =
        tester.widget<Container>(dock).decoration as BoxDecoration;
    expect(
      dockDecoration.color,
      scheme.surfaceContainer.withValues(alpha: 0.92),
    );
    expect(dockDecoration.borderRadius, BorderRadius.circular(999));
    expect(dockDecoration.border, isNotNull);
    expect(tester.widget<Container>(dock).margin, EdgeInsets.zero);

    // Active destination: Monet container, border, subtle glow and selected icon.
    final activeDecoration =
        circleContainer(tester, 'home').decoration as BoxDecoration;
    expect(activeDecoration.color, scheme.secondaryContainer);
    final activeBorder = activeDecoration.border! as Border;
    expect(activeBorder.top.color, scheme.primary.withValues(alpha: 0.45));
    expect(activeDecoration.boxShadow, isNotNull);
    expect(activeDecoration.boxShadow, isNotEmpty);
    expect(
      activeDecoration.boxShadow!.single.color,
      scheme.primary.withValues(alpha: 0.18),
    );
    expect(
      tester
          .widget<AnimatedNavIcon>(
            find.descendant(
              of: find.byKey(const Key('nav-circle-home')),
              matching: find.byType(AnimatedNavIcon),
            ),
          )
          .selected,
      isTrue,
    );

    // Inactive destination: transparent circle, subtle border, normal icon.
    final inactiveDecoration =
        circleContainer(tester, 'plan').decoration as BoxDecoration;
    expect(inactiveDecoration.color, Colors.transparent);
    final inactiveBorder = inactiveDecoration.border! as Border;
    expect(
      inactiveBorder.top.color,
      scheme.outlineVariant.withValues(alpha: 0.55),
    );
    expect(inactiveDecoration.boxShadow, anyOf(isNull, isEmpty));
    expect(
      tester
          .widget<AnimatedNavIcon>(
            find.descendant(
              of: find.byKey(const Key('nav-circle-plan')),
              matching: find.byType(AnimatedNavIcon),
            ),
          )
          .selected,
      isFalse,
    );

    // SafeArea reaches Android's bottom inset without extra bottom padding.
    final safeArea = tester.widget<SafeArea>(
      find.ancestor(of: dock, matching: find.byType(SafeArea)).first,
    );
    expect(safeArea.bottom, isTrue);
    expect(safeArea.minimum, EdgeInsets.zero);

    expect(storedPreference(), {'style': 'minimal'});

    // Profile draft, saved profile and session map are all unchanged.
    expect(find.text('Profile Settings'), findsOneWidget);
    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: find.byKey(nameFieldKey),
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text,
      'Alex',
    );
    expect(SessionState.name, 'Alex');
    expect(storedSession(), sessionBefore);

    // Reopening the panel highlights the persisted choice.
    await tester.tap(find.byKey(const Key('profile-cancel')));
    await tester.pumpAndSettle();
    await openPanel(tester);
    expect(selectedStyleOption(tester, 'minimal'), isTrue);

    // Switching back restores the full bar immediately.
    await tester.tap(find.byKey(const Key('nav-style-default')));
    await tester.pumpAndSettle();
    expect(NavigationPreferences.isDefault, isTrue);
    expect(find.byType(AnimatedNavIcon), findsWidgets);
    expect(storedPreference(), {'style': 'default'});
  });

  testWidgets('Minimal destinations use compact targets without losing any', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester);

    await tester.tap(find.byKey(const Key('profile-avatar-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nav-style-minimal')));
    await tester.pumpAndSettle();

    final keys = [
      'home',
      'plan',
      'calories',
      'generate',
      'saved',
      'logger',
      'pose',
    ];
    final dock = find.byKey(const Key('circular-navigation'));
    expect(dock, findsOneWidget);
    expect(tester.getSize(dock).width, lessThan(430));

    final dockRect = tester.getRect(dock);
    final rects = [
      for (final name in keys)
        tester.getRect(find.byKey(Key('nav-circle-$name'))),
    ];

    // The compact pill is centred and shorter than a full navigation bar.
    final screenWidth =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(dockRect.center.dx, closeTo(screenWidth / 2, 0.01));
    expect(dockRect.width, lessThan(430));
    expect(dockRect.height, lessThanOrEqualTo(52));
    expect(dockRect.left, greaterThanOrEqualTo(0));
    expect(dockRect.right, lessThanOrEqualTo(screenWidth));

    // Every circular destination receives an equal share; no destination is
    // flushed out or dropped. Inner padding remains symmetrical at both ends.
    expect(
      rects.first.left - dockRect.left,
      closeTo(dockRect.right - rects.last.right, 0.01),
    );
    final gaps = [
      for (var i = 0; i < rects.length - 1; i++)
        rects[i + 1].left - rects[i].right,
    ];
    for (final gap in gaps.skip(1)) {
      expect(gap, closeTo(gaps.first, 0.01));
    }

    for (final name in keys) {
      final finder = find.byKey(Key('nav-circle-$name'));
      expect(finder, findsOneWidget);
      final size = tester.getSize(finder);
      expect(size.width, lessThanOrEqualTo(40), reason: name);
      expect(size.height, lessThanOrEqualTo(40), reason: name);
      expect(size.shortestSide, greaterThanOrEqualTo(32), reason: name);
      expect(size.width, closeTo(size.height, 0.01), reason: name);
    }
  });

  testWidgets('Minimal dock follows dynamic Monet palette changes', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester);
    await openPanel(tester);
    await tester.tap(find.byKey(const Key('nav-style-minimal')));
    await tester.pumpAndSettle();

    final dock = find.byKey(const Key('circular-navigation'));
    final activeContainer = circleContainer(tester, 'home');
    final before = (activeContainer.decoration as BoxDecoration).color;

    ThemeController.seed.value = ThemeController.palettes[1].seed;
    ThemeController.paletteName.value = ThemeController.palettes[1].name;
    await tester.pumpAndSettle();

    final scheme = Theme.of(tester.element(dock)).colorScheme;
    final afterContainer = circleContainer(tester, 'home');
    final after = (afterContainer.decoration as BoxDecoration).color;
    expect(after, scheme.secondaryContainer);
    expect(after, isNot(before));
  });

  testWidgets('Minimal uses a full-screen Stack with floating bottom overlay', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester);
    await openPanel(tester);
    await tester.tap(find.byKey(const Key('nav-style-minimal')));
    await tester.pumpAndSettle();

    final dock = find.byKey(const Key('circular-navigation'));
    final scheme = Theme.of(tester.element(dock)).colorScheme;
    final scaffold = tester.widgetList<Scaffold>(find.byType(Scaffold)).first;
    expect(scaffold.backgroundColor, scheme.surface);
    expect(scaffold.backgroundColor, isNot(Colors.black));

    final overlay = tester.widget<Positioned>(
      find.byKey(const Key('minimal-floating-navigation')),
    );
    expect(overlay.left, 0);
    expect(overlay.right, 0);
    expect(overlay.bottom, 0);
    expect(overlay.top, isNull);

    final stack = tester.widget<Stack>(
      find
          .ancestor(
            of: find.byKey(const Key('minimal-floating-navigation')),
            matching: find.byType(Stack),
          )
          .first,
    );
    expect(stack.clipBehavior, Clip.none);

    final positionedChildren = stack.children.whereType<Positioned>().toList();
    expect(
      positionedChildren.any(
        (positioned) =>
            positioned.left == 0 &&
            positioned.right == 0 &&
            positioned.top == 0 &&
            positioned.bottom == 0,
      ),
      isTrue,
      reason: 'Route content fills behind the floating navigation.',
    );
    expect(
      positionedChildren.any((positioned) => positioned == overlay),
      isTrue,
    );
  });

  testWidgets('Minimal respects Android bottom inset without black padding', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester);
    await openPanel(tester);
    await tester.tap(find.byKey(const Key('nav-style-minimal')));
    await tester.pumpAndSettle();

    const bottomInset = 24.0;
    final physicalBottomInset = bottomInset * tester.view.devicePixelRatio;
    tester.view.viewPadding = FakeViewPadding(bottom: physicalBottomInset);
    tester.view.padding = FakeViewPadding(bottom: physicalBottomInset);
    await tester.pumpAndSettle();
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.view.resetPadding);

    final screenWidth =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;
    final screenHeight =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(screenWidth, greaterThan(0));
    final rect = tester.getRect(find.byKey(const Key('circular-navigation')));
    expect(rect.bottom, closeTo(screenHeight - bottomInset, 0.01));
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(screenWidth));
  });

  testWidgets('Minimal dock fits narrow and common Android widths', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester);
    await openPanel(tester);
    await tester.tap(find.byKey(const Key('nav-style-minimal')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('profile-cancel')));
    await tester.pumpAndSettle();

    final dock = find.byKey(const Key('circular-navigation'));
    for (final width in [320.0, 360.0, 412.0, 430.0]) {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      await tester.pumpAndSettle();

      final rect = tester.getRect(dock);
      expect(rect.left, greaterThanOrEqualTo(0), reason: 'width $width');
      expect(rect.right, lessThanOrEqualTo(width), reason: 'width $width');
      expect(rect.width, lessThanOrEqualTo(width), reason: 'width $width');
      expect(rect.center.dx, closeTo(width / 2, 0.01), reason: 'width $width');
      expect(rect.height, greaterThan(0), reason: 'width $width');

      for (final name in [
        'home',
        'plan',
        'calories',
        'generate',
        'saved',
        'logger',
        'pose',
      ]) {
        final itemRect = tester.getRect(find.byKey(Key('nav-circle-$name')));
        expect(itemRect.left, greaterThanOrEqualTo(0), reason: name);
        expect(itemRect.right, lessThanOrEqualTo(width), reason: name);
      }
    }
  });

  testWidgets('saved navigation style survives a simulated app restart', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester);
    await openPanel(tester);
    await tester.tap(find.byKey(const Key('nav-style-minimal')));
    await tester.pumpAndSettle();

    // Simulate what main() does on boot: clear notifiers, reload from Hive CE.
    SessionState.resetForTesting();
    await SessionState.ensureLoaded();
    expect(NavigationPreferences.style.value, NavigationStyle.minimal);

    await tester.pumpWidget(const WorkoutTrackingApp());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('circular-navigation')), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(AnimatedNavIcon), findsNWidgets(7));
    expect(SessionState.name, 'Alex');
  });
}
