import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/agent/agent_tools_app.dart';
import 'package:workout_app/services/local_store.dart';
import 'package:workout_app/state/diet_state.dart';
import 'package:workout_app/state/workout_state.dart';

void main() {
  late AppAgentTools tools;

  setUp(() async {
    await LocalStore.instance.resetForTesting();
    DietState.instance.reset();
    await DietState.instance.ensureLoaded();
    await WorkoutState.instance.reload(withDemoData: false);
    tools = AppAgentTools();
  });

  tearDown(() {
    DietState.instance.reset();
  });

  test('coerces strings, slot synonyms and relative dates', () async {
    final food = await tools.run('add_food', {
      'slot': 'morning',
      'name': 'Oats',
      'quantity': '2',
      'unit': 'pieces',
      'calories': '150 kcal',
      'date': 'yesterday',
    });

    expect(food.ok, isTrue);
    expect(food.message, startsWith('OK:'));
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    final entries = DietState.instance.day(yesterday).entries;
    expect(entries, hasLength(1));
    expect(entries.single.slotHour, AppAgentTools.slotSynonyms['breakfast']);
    expect(entries.single.calories, 150);
    expect(entries.single.detail, '2 pcs');
    expect(entries.single.quantityUnit, 'pcs');

    final workout = await tools.run('save_workout', {
      'name': 'Agent Push Day',
      'date': 'today',
      'exercises': [
        {
          'name': 'Incline Press',
          'sets': '4',
          'reps': '8-10',
          'weight_kg': '32.5 kg',
          'duration_min': '12',
        },
      ],
    });

    expect(workout.ok, isTrue);
    final saved = WorkoutState.instance.savedWorkouts;
    expect(saved, hasLength(1));
    expect(saved.single.name, 'Agent Push Day');
    expect(saved.single.duration, '12 min');
    final exercise = saved.single.exercises.single;
    expect(exercise.sets, '4 sets');
    expect(exercise.reps, '8-10');
    expect(exercise.pr, '32.5 kg');
    expect(exercise.note, '12 min');
  });

  test('log_exercise_set writes completed sets to Logger history', () async {
    final result = await tools.run('log_exercise_set', {
      'exercise': 'Bench Press',
      'set_count': 3,
      'reps': '8',
      'weight_kg': '60 kg',
    });

    expect(result.ok, isTrue);
    final logs = WorkoutState.instance.exerciseLogs;
    expect(logs, hasLength(1));
    final log = logs.single;
    expect(log.exerciseName, 'Bench Press');
    expect(log.category, 'Strength');
    expect(log.sets, hasLength(3));
    expect(log.sets.map((set) => set.setNumber), [1, 2, 3]);
    expect(log.sets.every((set) => set.reps == 8), isTrue);
    expect(log.sets.every((set) => set.weight == 60), isTrue);
    expect(result.structured!['session_id'], log.id);
    expect(WorkoutState.instance.savedWorkouts, isEmpty);
  });

  test('log_exercise_set appends sets to a matching Logger session', () async {
    await tools.run('log_exercise_set', {
      'exercise': 'Incline Dumbbell Press',
      'set_count': 1,
      'reps': 10,
      'weight_kg': 32,
    });
    final appended = await tools.run('log_exercise_set', {
      'exercise': 'Incline Dumbbell Press',
      'append': true,
      'sets': [
        {'reps': 8, 'weight_kg': 34},
        {'reps': 8, 'weight_kg': 36},
      ],
    });

    expect(appended.ok, isTrue);
    final logs = WorkoutState.instance.exerciseLogs;
    expect(logs, hasLength(1));
    expect(logs.single.category, 'Chest');
    expect(logs.single.sets.map((set) => set.setNumber), [1, 2, 3]);
    expect(logs.single.sets.map((set) => set.weight), [32.0, 34.0, 36.0]);
    expect(appended.structured!['set_count'], 2);
  });

  test('log_exercise_set refuses to invent missing reps', () async {
    final result = await tools.run('log_exercise_set', {
      'exercise': 'Squat',
      'set_count': 2,
    });
    expect(result.ok, isFalse);
    expect(result.message, contains('reps'));
    expect(WorkoutState.instance.exerciseLogs, isEmpty);
  });

  test('invalid slots return a precise error', () async {
    final badName = await tools.run('add_food', {
      'slot': 'brunch-ish',
      'name': 'Toast',
    });
    expect(badName.ok, isFalse);
    expect(badName.message, startsWith('ERROR:'));
    expect(badName.message, contains('Invalid slot'));

    final outOfRange = await tools.run('add_food', {
      'slot': 24,
      'name': 'Toast',
    });
    expect(outOfRange.ok, isFalse);
    expect(outOfRange.message, contains('slots must be 0-23'));
  });

  test('move_food moves an entry between real slots', () async {
    await tools.run('add_food', {
      'slot': 'breakfast',
      'name': 'Banana',
      'calories': 90,
    });

    final moved = await tools.run('move_food', {
      'from_slot': 'breakfast',
      'to_slot': 'lunch',
      'name': 'banana',
    });

    expect(moved.ok, isTrue);
    final entries = DietState.instance.day(DateTime.now()).entries;
    expect(entries, hasLength(1));
    expect(entries.single.slotHour, AppAgentTools.slotSynonyms['lunch']);
  });

  test('set_food_calories updates one slot entry without duplicating it',
      () async {
    await tools.run('add_food', {
      'slot': 'breakfast',
      'name': 'Eggs',
      'quantity': '2',
      'unit': 'pcs',
      'calories': 0,
    });
    final before = DietState.instance.day(DateTime.now()).entries.single;

    final updated = await tools.run('set_food_calories', {
      'slot': 'breakfast',
      'name': 'Eggs',
      'calories': 140,
    });

    expect(updated.ok, isTrue);
    expect(updated.message, contains('140 kcal'));
    final entries = DietState.instance.day(DateTime.now()).entries;
    expect(entries, hasLength(1));
    expect(entries.single.id, before.id);
    expect(entries.single.calories, 140);
    expect(entries.single.detail, before.detail);
    expect(entries.single.slotHour, before.slotHour);

    final missing = await tools.run('set_food_calories', {
      'slot': 'dinner',
      'name': 'Eggs',
      'calories': 100,
    });
    expect(missing.ok, isFalse);
    expect(missing.message, contains('No food named'));
  });

  test('remove_food and delete_workout return PendingAction', () async {
    await tools.run('add_food', {
      'slot': 'breakfast',
      'name': 'Oats',
      'calories': 200,
    });
    await tools.run('save_workout', {
      'name': 'Pending Delete',
      'exercises': [
        {'name': 'Squat'},
      ],
    });

    final remove = await tools.run('remove_food', {
      'slot': 'breakfast',
      'name': 'Oats',
    });
    expect(remove.ok, isTrue);
    expect(remove.isPending, isTrue);
    expect(remove.message, startsWith('OK: Confirmation required'));
    expect(DietState.instance.day(DateTime.now()).entries, hasLength(1));

    final confirmedRemove = await tools.confirm(remove.pendingAction!);
    expect(confirmedRemove.ok, isTrue);
    expect(DietState.instance.day(DateTime.now()).entries, isEmpty);

    final workoutId = WorkoutState.instance.savedWorkouts.single.id;
    final delete = await tools.run('delete_workout', {'id': workoutId});
    expect(delete.ok, isTrue);
    expect(delete.isPending, isTrue);
    expect(WorkoutState.instance.savedWorkouts, hasLength(1));

    final confirmedDelete = await tools.confirm(delete.pendingAction!);
    expect(confirmedDelete.ok, isTrue);
    expect(WorkoutState.instance.savedWorkouts, isEmpty);
  });
}
