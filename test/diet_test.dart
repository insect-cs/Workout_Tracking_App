import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/models/diet_models.dart';
import 'package:workout_app/screens/diet_screen.dart';
import 'package:workout_app/services/api_key_service.dart';
import 'package:workout_app/services/diet_export_service.dart';
import 'package:workout_app/services/local_store.dart';
import 'package:workout_app/state/diet_state.dart';

void main() {
  setUp(() async {
    await LocalStore.instance.resetForTesting();
    DietState.instance.reset();
    await ApiKeyStore.instance.resetForTesting();
  });

  test('slot labels cover every hour of the day', () {
    expect(slotLabel(0), '00:00 - 01:00');
    expect(slotLabel(9), '09:00 - 10:00');
    expect(slotLabel(23), '23:00 - 00:00');
  });

  test('food calories and water are deducted from their own goals', () {
    final now = DateTime(2026, 1, 1, 9);
    final food = DietEntry(
      id: 'f1',
      slotHour: 9,
      type: DietActivityType.food,
      label: 'Rice bowl',
      detail: 'Veg • 1 bowl',
      calories: 420,
      createdAt: now,
    );
    final water = DietEntry(
      id: 'w1',
      slotHour: 10,
      type: DietActivityType.water,
      label: 'Water',
      detail: '500 ml',
      waterMl: 500,
      createdAt: now,
    );
    final day = DietDay(
      calorieGoal: 2000,
      waterGoalMl: 2500,
      entries: [food, water],
    );

    expect(day.caloriesConsumed, 420);
    expect(day.caloriesRemaining, 1580);
    expect(day.waterConsumedMl, 500);
    expect(day.waterRemainingMl, 2000);
    expect(day.entriesForSlot(9), [food]);
    expect(day.entriesForSlot(10), [water]);
    expect(day.entriesForSlot(11), isEmpty);
  });

  test(
    'state keeps separate days and updates goals without losing entries',
    () {
      final store = DietState.instance;
      final today = DateTime(2026, 1, 1);
      final tomorrow = DateTime(2026, 1, 2);
      final entry = DietEntry(
        id: 'f1',
        slotHour: 12,
        type: DietActivityType.food,
        label: 'Salad',
        detail: 'Veg • 1 plate',
        calories: 180,
        createdAt: today,
      );

      store.addEntry(today, entry);
      store.setGoals(today, calorieGoal: 1800, waterGoalMl: 3000);

      expect(store.day(today).entries, [entry]);
      expect(store.day(today).calorieGoal, 1800);
      expect(store.day(today).waterGoalMl, 3000);
      expect(store.day(today).caloriesRemaining, 1620);
      expect(store.day(today).waterRemainingMl, 3000);
      expect(store.day(tomorrow).entries, isEmpty);

      store.removeEntry(today, 'f1');
      expect(store.day(today).entries, isEmpty);
      expect(store.day(today).calorieGoal, 1800);
    },
  );

  testWidgets('Diet screen shows today, 24 hourly slots and both goals', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(home: DietScreen(onBack: () {})));
    await tester.pumpAndSettle();

    expect(find.text('DIET'), findsOneWidget);
    expect(find.textContaining(DateTime.now().year.toString()), findsOneWidget);

    final slots = find.byWidgetPredicate(
      (widget) =>
          widget is Text && RegExp(r'^\d{2}:00$').hasMatch(widget.data ?? ''),
    );
    expect(slots, findsNWidgets(24));

    expect(find.text('CALORIE GOAL'), findsOneWidget);
    expect(find.text('WATER GOAL'), findsOneWidget);
    expect(find.text('Save goals'), findsOneWidget);
    expect(find.text('TIME SLOTS'), findsOneWidget);
  });

  testWidgets('daily and weekly Restore buttons reset both linked goal views', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 4200);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(home: DietScreen(onBack: () {})));
    await tester.pumpAndSettle();

    Finder fieldForLabel(String label) {
      final column = find.ancestor(
        of: find.text(label),
        matching: find.byType(Column),
      );
      return find.descendant(
        of: column.first,
        matching: find.byType(TextField),
      );
    }

    Future<void> replaceText(Finder field, String value) async {
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
      await tester.pump();
    }

    final restoreButtons = find.text('Restore');
    expect(restoreButtons, findsNWidgets(2));

    // Custom daily values are restored and reflected in weekly targets.
    await replaceText(fieldForLabel('CALORIE GOAL'), '2500');
    await replaceText(fieldForLabel('WATER GOAL'), '3000');
    await replaceText(fieldForLabel('REST GOAL'), '600');
    await replaceText(fieldForLabel('WEEK CALORIE GOAL'), '15000');
    await replaceText(fieldForLabel('WEEK WATER GOAL'), '21000');
    await replaceText(fieldForLabel('WEEK REST GOAL'), '4200');

    await tester.ensureVisible(restoreButtons.first);
    await tester.tap(restoreButtons.first);
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextField>(fieldForLabel('CALORIE GOAL')).controller!.text,
      '$kDefaultDailyCalorieGoal',
    );
    expect(
      tester.widget<TextField>(fieldForLabel('WATER GOAL')).controller!.text,
      '$kDefaultDailyWaterGoalMl',
    );
    expect(
      tester.widget<TextField>(fieldForLabel('REST GOAL')).controller!.text,
      '$kDefaultDailyRestGoalMinutes',
    );
    expect(
      tester
          .widget<TextField>(fieldForLabel('WEEK CALORIE GOAL'))
          .controller!
          .text,
      '$kDefaultWeeklyCalorieGoal',
    );
    expect(
      tester
          .widget<TextField>(fieldForLabel('WEEK WATER GOAL'))
          .controller!
          .text,
      '$kDefaultWeeklyWaterGoalMl',
    );
    expect(
      tester
          .widget<TextField>(fieldForLabel('WEEK REST GOAL'))
          .controller!
          .text,
      '$kDefaultWeeklyRestGoalMinutes',
    );

    // Change every linked field, then restore from the weekly card.
    await replaceText(fieldForLabel('CALORIE GOAL'), '2500');
    await replaceText(fieldForLabel('WATER GOAL'), '3000');
    await replaceText(fieldForLabel('REST GOAL'), '600');
    await replaceText(fieldForLabel('WEEK CALORIE GOAL'), '15000');
    await replaceText(fieldForLabel('WEEK WATER GOAL'), '21000');
    await replaceText(fieldForLabel('WEEK REST GOAL'), '4200');

    await tester.ensureVisible(restoreButtons.last);
    await tester.tap(restoreButtons.last);
    await tester.pumpAndSettle();

    expect(
      tester.widget<TextField>(fieldForLabel('CALORIE GOAL')).controller!.text,
      '$kDefaultDailyCalorieGoal',
    );
    expect(
      tester.widget<TextField>(fieldForLabel('WATER GOAL')).controller!.text,
      '$kDefaultDailyWaterGoalMl',
    );
    expect(
      tester.widget<TextField>(fieldForLabel('REST GOAL')).controller!.text,
      '$kDefaultDailyRestGoalMinutes',
    );
    expect(
      tester
          .widget<TextField>(fieldForLabel('WEEK CALORIE GOAL'))
          .controller!
          .text,
      '$kDefaultWeeklyCalorieGoal',
    );
    expect(
      tester
          .widget<TextField>(fieldForLabel('WEEK WATER GOAL'))
          .controller!
          .text,
      '$kDefaultWeeklyWaterGoalMl',
    );
    expect(
      tester
          .widget<TextField>(fieldForLabel('WEEK REST GOAL'))
          .controller!
          .text,
      '$kDefaultWeeklyRestGoalMinutes',
    );
  });

  testWidgets('saving water deducts it from the water intake goal', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(home: DietScreen(onBack: () {})));
    await tester.pumpAndSettle();

    await tester.tap(find.text('13:00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Water'));
    await tester.pumpAndSettle();

    final waterField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.hintText == 'e.g., 250',
    );
    await tester.enterText(waterField, '500');
    await tester.pump();
    await tester.tap(find.text('Save to this slot'));
    await tester.pumpAndSettle();

    final today = DateTime(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
    );
    final day = DietState.instance.day(today);
    expect(day.waterConsumedMl, 500);
    expect(day.waterRemainingMl, 2000);
    expect(day.caloriesConsumed, 0);
    expect(day.entriesForSlot(13).single.label, 'Water');
    expect(find.text('2000 ml'), findsOneWidget);
  });

  testWidgets('Food exposes optional Mark this Entry as input', (tester) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(home: DietScreen(onBack: () {})));
    await tester.pumpAndSettle();
    await tester.tap(find.text('09:00'));
    await tester.pumpAndSettle();

    final field = find.byKey(const Key('food-marked-as'));
    expect(field, findsOneWidget);
    expect(find.text('Mark this Entry as'), findsOneWidget);
    expect(find.byKey(const Key('food-is-user-input')), findsNothing);
    expect(
      tester.widget<TextField>(field).decoration?.hintText,
      'This will be based on user input',
    );
    await tester.enterText(field, 'This will be based on user input');
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(field).controller?.text,
      'This will be based on user input',
    );
  });

  testWidgets('Workout records target muscle exercises and duration', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(home: DietScreen(onBack: () {})));
    await tester.pumpAndSettle();
    await tester.tap(find.text('13:00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Workout'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('workout-target-muscle')), findsOneWidget);
    expect(
      find.byKey(const Key('workout-exercises-performed')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('workout-duration')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('workout-target-muscle')),
      'Chest',
    );
    await tester.enterText(
      find.byKey(const Key('workout-exercises-performed')),
      'Bench press\nIncline press\nChest fly',
    );
    await tester.enterText(find.byKey(const Key('workout-duration')), '45');
    await tester.tap(find.text('Save to this slot'));
    await tester.pumpAndSettle();

    final today = DateTime(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
    );
    final entries = DietState.instance
        .day(today)
        .entriesForSlot(13)
        .where((entry) => entry.type == DietActivityType.workout);
    expect(entries, hasLength(1));
    final workout = entries.single;
    expect(workout.targetMuscle, 'Chest');
    expect(workout.exercisesPerformed, contains('Bench press'));
    expect(workout.exercisesPerformed, contains('Incline press'));
    expect(workout.exercisesPerformed, contains('Chest fly'));
    expect(workout.workoutDurationMinutes, 45);
    expect(workout.startedAt, today.add(const Duration(hours: 13)));
    expect(workout.endedAt, today.add(const Duration(hours: 13, minutes: 45)));

    final restored = DietEntry.fromJson(workout.toJson());
    expect(restored.targetMuscle, 'Chest');
    expect(restored.exercisesPerformed, workout.exercisesPerformed);
    expect(restored.workoutDurationMinutes, 45);
  });

  testWidgets('food validation asks for an API key before calling Gemini', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 4200);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(home: DietScreen(onBack: () {})));
    await tester.pumpAndSettle();

    await tester.tap(find.text('09:00'));
    await tester.pumpAndSettle();

    final itemField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.hintText == 'e.g., Grilled chicken bowl',
    );
    final quantityField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.decoration?.hintText == 'e.g., 1 bowl (250 g)',
    );
    await tester.enterText(itemField, 'Grilled chicken');
    await tester.enterText(quantityField, '200 g');
    await tester.pump();

    await tester.tap(find.text('Validate with Gemini'));
    await tester.pumpAndSettle();

    expect(find.text('Add Gemini API key'), findsOneWidget);
    expect(find.text('Validate with Gemini'), findsOneWidget);
  });

  test('rest activities track sleep and survive JSON round trips', () {
    final entry = DietEntry(
      id: 'r1',
      slotHour: 22,
      type: DietActivityType.rest,
      label: 'Rest',
      detail: '7h 30m',
      sleepMinutes: 450,
      createdAt: DateTime(2026, 1, 5, 22),
    );
    final day = DietDay(entries: [entry]);

    expect(day.sleepMinutes, 450);
    final restoredEntry = DietEntry.fromJson(entry.toJson());
    expect(restoredEntry.type, DietActivityType.rest);
    expect(restoredEntry.sleepMinutes, 450);
    expect(DietDay.fromJson(day.toJson()).sleepMinutes, 450);
  });

  test('weekly goals deduct each day and highlight days at 50 percent', () {
    final store = DietState.instance;
    final monday = DateTime(2026, 1, 5);
    final tuesday = DateTime(2026, 1, 6);

    expect(store.weekGoals(monday).calorieGoal, kDefaultWeeklyCalorieGoal);
    expect(store.weekGoals(monday).waterGoalMl, kDefaultWeeklyWaterGoalMl);

    store.setWeekGoals(monday, calorieGoal: 12000, waterGoalMl: 14000);
    store.addEntry(
      monday,
      DietEntry(
        id: 'f1',
        slotHour: 9,
        type: DietActivityType.food,
        label: 'Oats',
        detail: 'Veg • 1 bowl',
        calories: 600,
        createdAt: monday,
      ),
    );
    store.addEntry(
      tuesday,
      DietEntry(
        id: 'w1',
        slotHour: 10,
        type: DietActivityType.water,
        label: 'Water',
        detail: '1250 ml',
        waterMl: 1250,
        createdAt: tuesday,
      ),
    );

    final consumed = store.weekConsumed(tuesday);
    expect(consumed.calories, 600);
    expect(consumed.waterMl, 1250);
    expect(store.weekGoals(tuesday).calorieGoal, 12000);
    expect(store.day(monday).isGoalHalfMet, isFalse);
    expect(store.day(tuesday).isGoalHalfMet, isTrue);

    final summary = store.buildSummary(tuesday);
    expect(summary.scope, 'All activities up to now');
    expect(summary.totalCalories, 600);
    expect(summary.totalWaterMl, 1250);
    expect(summary.daysGoalMet, 1);
    expect(summary.entries.length, 2);
  });

  test('daily goal edits update weekly goals and vice versa', () async {
    final store = DietState.instance;
    final monday = DateTime(2026, 1, 5);
    final tuesday = DateTime(2026, 1, 6);

    store.setGoals(
      tuesday,
      calorieGoal: 1800,
      waterGoalMl: 2100,
      restGoalMinutes: 420,
    );
    expect(store.weekGoals(tuesday).calorieGoal, 1800 * 7);
    expect(store.weekGoals(tuesday).waterGoalMl, 2100 * 7);
    expect(store.weekGoals(tuesday).restGoalMinutes, 420 * 7);

    store.setWeekGoals(
      monday,
      calorieGoal: 14000,
      waterGoalMl: 17500,
      restGoalMinutes: 3360,
    );
    for (final date in DietState.weekDates(monday)) {
      expect(store.day(date).calorieGoal, 2000);
      expect(store.day(date).waterGoalMl, 2500);
      expect(store.day(date).restGoalMinutes, 480);
    }
    expect(store.weekGoals(tuesday).calorieGoal, 14000);
    expect(store.weekGoals(tuesday).waterGoalMl, 17500);
    expect(store.weekGoals(tuesday).restGoalMinutes, 3360);

    // Both views survive an app restart / session reload.
    await store.reload();
    expect(store.day(monday).calorieGoal, 2000);
    expect(store.weekGoals(monday).waterGoalMl, 17500);
    expect(store.buildSummary(monday).weekRestGoalMinutes, 3360);
  });

  test('diet summary CSV contains daily breakdown and activity log', () {
    final store = DietState.instance;
    final today = DateTime(2026, 1, 5);
    store.addEntry(
      today,
      DietEntry(
        id: 'r1',
        slotHour: 22,
        type: DietActivityType.rest,
        label: 'Rest',
        detail: '7h 30m',
        sleepMinutes: 450,
        createdAt: today,
      ),
    );

    final csv = DietExportService.buildCsv(store.buildSummary(today));
    expect(csv, contains('Diet Summary Export'));
    expect(csv, contains('DAILY BREAKDOWN'));
    expect(csv, contains('ACTIVITY LOG'));
    expect(csv, contains('GRAPH DATA'));
    expect(csv, contains('Calories bar'));
    expect(csv, contains('█'));
    expect(csv, contains('Rest'));
    expect(csv, contains('450'));
    // The activity type is shown as a readable label, not the raw enum code.
    expect(csv, contains('Sleep,Rest,'));
    expect(csv, isNot(contains(',rest,')));
  });

  test('rest goals are editable and persist in daily and weekly state', () {
    final day = DietDay(restGoalMinutes: 420);
    expect(DietDay.fromJson(day.toJson()).restGoalMinutes, 420);
    expect(
      DietWeekGoals.fromJson(DietWeekGoals(restGoalMinutes: 2940).toJson())
          .restGoalMinutes,
      2940,
    );

    final store = DietState.instance;
    final monday = DateTime(2026, 1, 5);
    store.setGoals(monday, restGoalMinutes: 420);
    store.addEntry(
      monday,
      DietEntry(
        id: 'r1',
        slotHour: 22,
        type: DietActivityType.rest,
        label: 'Rest',
        detail: '7h',
        sleepMinutes: 420,
        createdAt: monday,
      ),
    );
    expect(store.day(monday).restGoalMinutes, 420);
    expect(store.day(monday).sleepRemainingMinutes, 0);
    expect(store.day(monday).restProgress, 1);

    store.setWeekGoals(monday, restGoalMinutes: 2940);
    expect(store.weekGoals(monday).restGoalMinutes, 2940);
    expect(store.buildSummary(monday).weekRestGoalMinutes, 2940);
  });

  test('food quantity units are stored and offered in the slot editor', () {
    expect(kFoodQuantityUnits, ['g', 'mg', 'ml', 'pcs']);
    final entry = DietEntry(
      id: 'f1',
      slotHour: 9,
      type: DietActivityType.food,
      label: 'Oats',
      detail: 'Veg • 50 g',
      quantityUnit: 'mg',
      createdAt: DateTime(2026, 1, 5),
    );
    expect(DietEntry.fromJson(entry.toJson()).quantityUnit, 'mg');
  });

  testWidgets('diet screen exposes weekly goals, summary and rest activity', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(home: DietScreen(onBack: () {})));
    await tester.pumpAndSettle();

    expect(find.text('WEEKLY GOALS'), findsOneWidget);
    expect(find.text('Save week goals'), findsOneWidget);
    expect(find.text('DIET SUMMARY'), findsOneWidget);

    await tester.tap(find.text('DIET SUMMARY'));
    await tester.pumpAndSettle();
    expect(find.text('Export as CSV'), findsOneWidget);
    expect(find.text('Export as PDF'), findsOneWidget);
    expect(find.text('All time'), findsOneWidget);
    expect(find.text('Select days'), findsOneWidget);
    expect(find.text('Last 7 days'), findsOneWidget);
    final sheetContext = tester.element(find.text('Export as CSV'));
    Navigator.of(sheetContext).pop();
    await tester.pumpAndSettle();

    await tester.tap(find.text('23:00'));
    await tester.pumpAndSettle();

    // The tapped slot gets an unmistakable selected state and a banner.
    expect(find.byKey(const Key('slot-selection-banner')), findsOneWidget);
    expect(find.textContaining('Selected 23:00'), findsOneWidget);

    // Idle slots are marked red via semantics; the food editor offers all
    // four quantity units.
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == 'Empty slot 23:00',
      ),
      findsOneWidget,
    );
    final unitDropdown = find
        .byType(DropdownButton<String>)
        .evaluate()
        .map((element) => element.widget as DropdownButton<String>)
        .firstWhere(
          (widget) => widget.items?.any((item) => item.value == 'pcs') ?? false,
        );
    expect(
      unitDropdown.items!.map((item) => item.value).toList(),
      kFoodQuantityUnits,
    );

    await tester.tap(find.text('Rest'));
    await tester.pumpAndSettle();

    final hoursField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.hintText == 'e.g., 7',
    );
    final minutesField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.hintText == 'e.g., 30',
    );
    await tester.enterText(hoursField, '7');
    await tester.enterText(minutesField, '30');
    await tester.pump();
    await tester.tap(find.text('Save to this slot'));
    await tester.pumpAndSettle();

    final today = DateTime(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
    );
    final day = DietState.instance.day(today);
    expect(day.sleepMinutes, 450);
    expect(day.entriesForSlot(23).single.type, DietActivityType.rest);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == 'Filled slot 23:00',
      ),
      findsOneWidget,
    );
  });
}
