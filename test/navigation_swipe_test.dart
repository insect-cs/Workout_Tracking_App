import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/agent/agent_history_store.dart';
import 'package:workout_app/agent/tui_execution.dart';
import 'package:workout_app/main.dart';
import 'package:workout_app/screens/agent_chat_screen.dart';
import 'package:workout_app/screens/calories_screen.dart';
import 'package:workout_app/screens/home_screen.dart';
import 'package:workout_app/screens/plan_screen.dart';
import 'package:workout_app/screens/pose_tracking_screen.dart';
import 'package:workout_app/screens/workout_input_screen.dart';
import 'package:workout_app/services/api_key_service.dart';
import 'package:workout_app/services/local_store.dart';
import 'package:workout_app/state/navigation_preferences.dart';
import 'package:workout_app/state/session_state.dart';
import 'package:workout_app/theme/theme_controller.dart';

/// Horizontal section swipes exist only in Minimal mode and stay out of the
/// way of scrolling, carousels, forms and Agent chat.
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

  Future<void> swipe(WidgetTester tester, Finder target, Offset offset) async {
    final center = tester.getCenter(target);
    final gesture = await tester.startGesture(center);
    await gesture.moveBy(offset);
    await gesture.up();
    // Pump a bounded amount: Pose tracking runs a continuous ticker, so a full
    // pumpAndSettle never completes on that screen.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
  }

  testWidgets('swipe left/right follows the seven-section order and boundaries',
      (tester) async {
    await pumpApp(tester);
    await createNewUser(tester);
    await chooseMinimal(tester);

    expect(find.byKey(const Key('section-swipe-scope')), findsOneWidget);
    expect(find.byType(HomeScreen), findsOneWidget);

    Future<void> swipeContent(Offset offset) =>
        swipe(tester, find.byType(ListView).first, offset);

    // Home -> Plan -> Calories -> Generate.
    await swipeContent(const Offset(-120, 0));
    expect(find.byType(PlanScreen), findsOneWidget);
    await swipeContent(const Offset(-120, 0));
    expect(find.byType(CaloriesScreen), findsOneWidget);
    await swipeContent(const Offset(-120, 0));
    expect(find.byType(WorkoutInputScreen), findsOneWidget);

    // Right walks the same order backwards.
    await swipeContent(const Offset(120, 0));
    expect(find.byType(CaloriesScreen), findsOneWidget);
    await swipeContent(const Offset(120, 0));
    expect(find.byType(PlanScreen), findsOneWidget);
    await swipeContent(const Offset(120, 0));
    expect(find.byType(HomeScreen), findsOneWidget);

    // Left boundary: no wrap-around past Home.
    await swipeContent(const Offset(120, 0));
    expect(find.byType(HomeScreen), findsOneWidget);

    // Right boundary: no wrap-around past Pose.
    for (var i = 0; i < 6; i++) {
      await swipeContent(const Offset(-120, 0));
    }
    expect(find.byType(PoseTrackingScreen), findsOneWidget);
    await swipeContent(const Offset(-120, 0));
    expect(find.byType(PoseTrackingScreen), findsOneWidget);
  });

  testWidgets('vertical, diagonal, form and carousel gestures do not navigate',
      (tester) async {
    await pumpApp(tester);
    await createNewUser(tester);
    await chooseMinimal(tester);

    // Normal vertical scrolling stays a scroll, not a section switch.
    await swipe(tester, find.byType(ListView).first, const Offset(0, -200));
    expect(find.byType(HomeScreen), findsOneWidget);

    // Horizontal movement must dominate vertical by at least 1.5x.
    await swipe(tester, find.byType(ListView).first, const Offset(-100, 90));
    expect(find.byType(HomeScreen), findsOneWidget);

    // Text fields (Home's search bar) keep their own gesture.
    await swipe(tester, find.byType(TextField).first, const Offset(-120, 0));
    expect(find.byType(HomeScreen), findsOneWidget);

    // Horizontal category carousel/chips win the gesture arena.
    await swipe(
      tester,
      find.widgetWithText(FilterChip, 'CHEST'),
      const Offset(-120, 0),
    );
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('Agent chat has no global swipe navigation', (tester) async {
    await pumpApp(tester);
    await createNewUser(tester);
    await chooseMinimal(tester);

    await tester.tap(find.text('AI Agent mode'));
    await tester.pumpAndSettle();
    expect(find.byType(AgentChatScreen), findsOneWidget);

    await swipe(tester, find.byType(AgentChatScreen), const Offset(-120, 0));
    expect(find.byType(AgentChatScreen), findsOneWidget);
  });

  testWidgets('Default mode has no swipe scope at all', (tester) async {
    await pumpApp(tester);
    await createNewUser(tester);

    expect(NavigationPreferences.isDefault, isTrue);
    expect(find.byKey(const Key('section-swipe-scope')), findsNothing);

    await swipe(tester, find.byType(ListView).first, const Offset(-120, 0));
    expect(find.byType(HomeScreen), findsOneWidget);
  });
}
