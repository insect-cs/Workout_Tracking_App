import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/agent/agent_history_store.dart';
import 'package:workout_app/agent/tui_execution.dart';
import 'package:workout_app/main.dart';
import 'package:workout_app/screens/calories_screen.dart';
import 'package:workout_app/screens/exercise_logger_screen.dart';
import 'package:workout_app/screens/home_screen.dart';
import 'package:workout_app/screens/plan_screen.dart';
import 'package:workout_app/screens/pose_tracking_screen.dart';
import 'package:workout_app/screens/saved_workouts_screen.dart';
import 'package:workout_app/screens/workout_input_screen.dart';
import 'package:workout_app/services/api_key_service.dart';
import 'package:workout_app/services/local_store.dart';
import 'package:workout_app/state/navigation_preferences.dart';
import 'package:workout_app/state/session_state.dart';
import 'package:workout_app/state/workout_state.dart';
import 'package:workout_app/theme/nav_animations.dart';
import 'package:workout_app/theme/theme_controller.dart';

const destinations = <String, Type>{
  'Home': HomeScreen,
  'Plan': PlanScreen,
  'Calories': CaloriesScreen,
  'Generate': WorkoutInputScreen,
  'Saved': SavedWorkoutsScreen,
  'Logger': ExerciseLoggerScreen,
  'Pose': PoseTrackingScreen,
};

const circleKeys = <String, String>{
  'home': 'Home',
  'plan': 'Plan',
  'calories': 'Calories',
  'generate': 'Generate',
  'saved': 'Saved',
  'logger': 'Logger',
  'pose': 'Pose',
};

/// Every destination must work in both navigation modes, with the existing
/// Home profile draft-collapse stack behaviour left intact.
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

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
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

  Future<void> chooseMinimal(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('profile-avatar-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nav-style-minimal')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('profile-cancel')));
    await tester.pumpAndSettle();
  }

  testWidgets('Default mode reaches all seven labelled destinations', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester);

    for (final entry in destinations.entries) {
      await tester.tap(find.widgetWithText(NavigationDestination, entry.key));
      await settle(tester);
      expect(find.byType(entry.value), findsOneWidget, reason: entry.key);
    }
  });

  testWidgets('Switching navigation style preserves route and active section', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester);

    await tester.tap(find.widgetWithText(NavigationDestination, 'Plan'));
    await settle(tester);
    expect(find.byType(PlanScreen), findsOneWidget);

    NavigationPreferences.setStyle(NavigationStyle.minimal);
    await tester.pumpAndSettle();
    expect(find.byType(PlanScreen), findsOneWidget);
    expect(
      tester
          .widget<AnimatedNavIcon>(
            find.descendant(
              of: find.byKey(const Key('nav-circle-plan')),
              matching: find.byType(AnimatedNavIcon),
            ),
          )
          .selected,
      isTrue,
    );

    NavigationPreferences.setStyle(NavigationStyle.defaultStyle);
    await tester.pumpAndSettle();
    expect(find.byType(PlanScreen), findsOneWidget);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      1,
    );
  });

  testWidgets('Minimal mode reaches all seven circular destinations and '
      'keeps the active icon highlighted', (tester) async {
    await pumpApp(tester);
    await createNewUser(tester);
    await chooseMinimal(tester);

    for (final entry in circleKeys.entries) {
      final key = Key('nav-circle-${entry.key}');
      await tester.tap(find.byKey(key));
      await settle(tester);
      expect(
        find.byType(destinations[entry.value]!),
        findsOneWidget,
        reason: key.toString(),
      );
      expect(
        tester
            .widget<AnimatedNavIcon>(
              find.descendant(
                of: find.byKey(key),
                matching: find.byType(AnimatedNavIcon),
              ),
            )
            .selected,
        isTrue,
        reason: 'active icon for ${entry.value}',
      );
    }

    // The saved style survives a simulated restart with all other state reset.
    SessionState.resetForTesting();
    await SessionState.ensureLoaded();
    expect(NavigationPreferences.style.value, NavigationStyle.minimal);
    await tester.pumpWidget(const WorkoutTrackingApp());
    await settle(tester);
    expect(find.byKey(const Key('circular-navigation')), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('Minimal floating dock leaves bottom scroll clearance', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester);
    await chooseMinimal(tester);

    final dock = find.byKey(const Key('circular-navigation'));
    final navTop = tester.getRect(dock).top;
    final list = find.byType(ListView).first;
    final scrollableFinder = find
        .descendant(of: list, matching: find.byType(Scrollable))
        .first;
    final scrollable = tester.state<ScrollableState>(scrollableFinder);
    final lastName = WorkoutState.instance.exerciseCatalog.last.name;

    // Lazily built lists can discover more extent after their first scroll;
    // scroll twice to reach the true end, including added dock clearance.
    for (var i = 0; i < 2; i++) {
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();
    }

    final lastRect = tester.getRect(find.text(lastName).last);
    expect(lastRect.bottom, lessThanOrEqualTo(navTop + 0.01));
  });

  testWidgets('Minimal circular destinations reject square-corner presses', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester);
    await chooseMinimal(tester);

    final destination = find.byKey(const Key('nav-circle-plan'));
    final rect = tester.getRect(destination);

    // The pressable target is a true circle, not just a circular paint layer
    // inside a square hit test. The corner lies outside the painted button.
    await tester.tapAt(rect.topLeft + const Offset(1, 1));
    await settle(tester);
    expect(find.byType(PlanScreen), findsNothing);

    final inkWell = tester.widget<InkWell>(destination);
    expect(inkWell.customBorder, isA<CircleBorder>());
  });
}
