import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/screens/exercise_logger_screen.dart';
import 'package:workout_app/services/local_store.dart';
import 'package:workout_app/state/workout_state.dart';

void main() {
  setUp(() async {
    await LocalStore.instance.resetForTesting();
  });

  testWidgets('target exercise can be typed and is used by the logger', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = WorkoutState();
    await tester.pumpWidget(
      MaterialApp(
        home: ExerciseLoggerScreen(
          state: state,
          onBackToHome: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('TARGET EXERCISE'), findsOneWidget);
    final nameField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.hintText == 'Type an exercise name',
    );
    expect(nameField, findsOneWidget);
    // The existing library picker is still available.
    expect(find.byType(DropdownButton<String>), findsOneWidget);

    await tester.enterText(nameField, 'Cable Fly');
    await tester.pump();
    expect(find.text('Cable Fly'), findsWidgets);

    await tester.tap(find.textContaining('Complete Set & Start Rest Timer'));
    await tester.pump();
    await tester.tap(find.text('Save Completed Session to History'));
    await tester.pumpAndSettle();

    expect(state.exerciseLogs, isNotEmpty);
    // Newest sessions are stored first.
    expect(state.exerciseLogs.first.exerciseName, 'Cable Fly');
  });

  testWidgets('picking from the library updates the editable name field', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: ExerciseLoggerScreen(
          state: WorkoutState(),
          onBackToHome: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Barbell Deadlift').last);
    await tester.pumpAndSettle();

    final nameField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.hintText == 'Type an exercise name',
    );
    expect(
      tester.widget<TextField>(nameField).controller?.text,
      'Barbell Deadlift',
    );
  });
}
