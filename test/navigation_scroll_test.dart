import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/agent/agent_history_store.dart';
import 'package:workout_app/agent/tui_execution.dart';
import 'package:workout_app/main.dart';
import 'package:workout_app/services/api_key_service.dart';
import 'package:workout_app/services/local_store.dart';
import 'package:workout_app/state/navigation_preferences.dart';
import 'package:workout_app/state/session_state.dart';
import 'package:workout_app/theme/theme_controller.dart';

/// Scroll behaviour is scoped to the Minimal circular dock: down hides it, up
/// and the top of a scroll bring it back, and section changes always restore
/// it. Default must never react to scrolling.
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

  const dockKey = Key('circular-navigation');
  const bottomKey = Key('bottom-navigation');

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
    expect(NavigationPreferences.style.value, NavigationStyle.minimal);
    expect(find.byKey(dockKey), findsOneWidget);
  }

  testWidgets('minimal dock hides down, returns up/top and on section switch', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester);
    await chooseMinimal(tester);

    // Exactly one ancestor observer owns scroll detection; no controllers are
    // attached per screen, which keeps nested scrollers working.
    expect(find.byKey(const Key('scroll-navigation-observer')), findsOneWidget);

    final list = find.byType(ListView).first;

    // Scroll down: the dock slides below the screen and is removed once the
    // 300ms animation finishes.
    await tester.drag(list, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.byKey(bottomKey), findsOneWidget);
    expect(find.byKey(dockKey), findsNothing);

    // Scroll up (without reaching the top): the dock comes back.
    await tester.drag(list, const Offset(0, 80));
    await tester.pumpAndSettle();
    expect(find.byKey(dockKey), findsOneWidget);

    // Reaching the very top always shows it.
    await tester.drag(list, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.byKey(dockKey), findsNothing);
    await tester.drag(list, const Offset(0, 600));
    await tester.pumpAndSettle();
    expect(find.byKey(dockKey), findsOneWidget);

    // Switching sections restores it even from a hidden state.
    await tester.drag(list, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(find.byKey(dockKey), findsNothing);
    await tester.tap(find.byIcon(Icons.bookmark_border));
    await tester.pumpAndSettle();
    expect(find.byKey(dockKey), findsOneWidget);
  });

  testWidgets('explicit scrollDelta drives hiding without an offset baseline', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester);
    await chooseMinimal(tester);

    final scrollFinder = find.byType(Scrollable);
    final states = tester.stateList<ScrollableState>(scrollFinder).toList();
    var scrollIndex = -1;
    for (var i = 0; i < states.length; i++) {
      final metrics = states[i].position;
      if (metrics.axis == Axis.vertical && metrics.maxScrollExtent > 0) {
        scrollIndex = i;
        break;
      }
    }
    expect(scrollIndex, greaterThanOrEqualTo(0));

    final context = tester.element(scrollFinder.at(scrollIndex));
    ScrollUpdateNotification(
      metrics: FixedScrollMetrics(
        pixels: 24,
        minScrollExtent: 0,
        maxScrollExtent: 500,
        viewportDimension: 300,
        axisDirection: AxisDirection.down,
        devicePixelRatio: 1,
      ),
      context: context,
      scrollDelta: 24,
    ).dispatch(context);
    await tester.pumpAndSettle();

    expect(find.byKey(dockKey), findsNothing);
  });

  testWidgets('default navigation keeps its normal layout while scrolling', (
    tester,
  ) async {
    await pumpApp(tester);
    await createNewUser(tester);

    expect(NavigationPreferences.isDefault, isTrue);
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byKey(bottomKey), findsNothing);

    await tester.drag(find.byType(ListView).first, const Offset(0, -300));
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byKey(bottomKey), findsNothing);
  });
}
