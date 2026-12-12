import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/agent/agent_tool.dart';
import 'package:workout_app/agent/agent_tools_app.dart';
import 'package:workout_app/ai/ai_mode.dart';
import 'package:workout_app/models/diet_models.dart';
import 'package:workout_app/services/local_store.dart';
import 'package:workout_app/services/performance_grading_engine.dart';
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
    LocalStore.instance.setNamespace(LocalStore.guestNamespace);
  });

  Map<String, dynamic> payload(Object? result) =>
      (result as ToolResult).structured ?? const <String, dynamic>{};

  test('log_workout populates intersecting hourly slots and records one Logger session', () async {
    final result = await tools.run('log_workout', {
      'name': 'Squat',
      'start': '2026-01-05T06:30',
      'end': '2026-01-05T08:15',
    });
    expect(result.ok, isTrue);
    expect(result.message, startsWith('OK:'));
    final data = payload(result);
    final sessionId = data['session_id'] as String;
    final slotHours = (data['slot_hours'] as List).cast<int>().toList();
    expect(slotHours, [6, 7, 8]);

    final day = DietState.instance.day(DateTime(2026, 1, 5));
    final workoutEntries = day.entries
        .where((entry) => entry.type == DietActivityType.workout)
        .toList();
    expect(workoutEntries.map((entry) => entry.slotHour), [6, 7, 8]);
    for (final entry in workoutEntries) {
      expect(entry.sessionId, sessionId);
      expect(entry.startedAt, DateTime(2026, 1, 5, 6, 30));
      expect(entry.endedAt, DateTime(2026, 1, 5, 8, 15));
      expect(entry.label, 'Squat');
    }

    // The complete workout session is stored once in Logger history, even
    // though it occupies three hourly slots.
    final logs = WorkoutState.instance.exerciseLogs
        .where((log) => log.id == sessionId)
        .toList();
    expect(logs, hasLength(1));
    expect(logs.single.totalDurationSeconds, 6300);
    expect(logs.single.exerciseName, 'Squat');
  });

  test(
    'log_sleep crossing midnight splits into hourly slots with real overlap',
    () async {
      final result = await tools.run('log_sleep', {
        'start': '2026-01-05T22:30',
        'end': '2026-01-06T06:15',
      });
      expect(result.ok, isTrue);
      final data = payload(result);
      final sessionId = data['session_id'] as String;
      final slotHours = (data['slot_hours'] as List).cast<int>().toList();
      expect(slotHours, containsAll([22, 23, 0, 1, 2, 3, 4, 5, 6]));
      expect(slotHours.length, 9);

      final day5 = DietState.instance.day(DateTime(2026, 1, 5));
      final day6 = DietState.instance.day(DateTime(2026, 1, 6));
      final restEntries = [
        ...day5.entries.where((entry) => entry.type == DietActivityType.rest),
        ...day6.entries.where((entry) => entry.type == DietActivityType.rest),
      ];
      expect(restEntries, hasLength(9));
      for (final entry in restEntries) {
        expect(entry.sessionId, sessionId);
        expect(entry.startedAt, DateTime(2026, 1, 5, 22, 30));
        expect(entry.endedAt, DateTime(2026, 1, 6, 6, 15));
      }
      // Overlaps: 22:30-23:00 (30), 23:00-00:00 (60), 00:00-06:00 (360),
      // 06:00-06:15 (15) = 465 min total.
      expect(
        restEntries.fold<int>(0, (sum, entry) => sum + entry.sleepMinutes),
        465,
      );
      expect(day5.sleepMinutes, 90);
      expect(day6.sleepMinutes, 375);
    },
  );

  test('resubmitting the same sleep session creates no duplicates', () async {
    final first = await tools.run('log_sleep', {
      'start': '2026-01-05T22:00',
      'end': '2026-01-05T23:00',
    });
    expect(first.ok, isTrue);
    final sessionId = payload(first)['session_id'] as String;

    final second = await tools.run('log_sleep', {
      'start': '2026-01-05T22:00',
      'end': '2026-01-05T23:00',
      'session_id': sessionId,
    });
    expect(second.ok, isTrue);
    expect(second.message, contains('already logged'));

    final day = DietState.instance.day(DateTime(2026, 1, 5));
    final sleepEntries = day.entries
        .where((entry) => entry.type == DietActivityType.rest)
        .toList();
    expect(sleepEntries, hasLength(1));
    expect(sleepEntries.single.sleepMinutes, 60);
  });

  test(
    'missing start, end or workout name is an error, not an invented value',
    () async {
      final missingStart = await tools.run('log_sleep', {});
      expect(missingStart.ok, isFalse);
      expect(missingStart.message, contains('Missing "start"'));

      final missingEnd = await tools.run('log_sleep', {
        'start': '2026-01-05T22:00',
      });
      expect(missingEnd.ok, isFalse);
      expect(missingEnd.message, contains('Missing "end"'));

      final invalidEnd = await tools.run('log_sleep', {
        'start': '2026-01-05T22:00',
        'end': 'not a time',
      });
      expect(invalidEnd.ok, isFalse);

      final noName = await tools.run('log_workout', {
        'start': '2026-01-05T06:00',
        'end': '2026-01-05T07:00',
      });
      expect(noName.ok, isFalse);
      expect(noName.message, contains('name'));
    },
  );

  test('multiple activities can share one hourly slot and existing entries are preserved', () async {
    await tools.run('add_food', {
      'slot': 7,
      'name': 'Banana',
      'calories': 100,
      'date': '2026-01-05',
    });
    final sleep = await tools.run('log_sleep', {
      'start': '2026-01-05T07:30',
      'end': '2026-01-05T08:30',
    });
    expect(sleep.ok, isTrue);

    final day = DietState.instance.day(DateTime(2026, 1, 5));
    final slot7 = day.entries.where((entry) => entry.slotHour == 7).toList();
    expect(slot7, hasLength(2));
    expect(
      slot7.map((entry) => entry.type),
      containsAll([DietActivityType.food, DietActivityType.rest]),
    );
    final food = slot7.firstWhere(
      (entry) => entry.type == DietActivityType.food,
    );
    expect(food.calories, 100);

    // A workout overlapping the same slot adds another activity without
    // touching the existing food entry.
    final workout = await tools.run('log_workout', {
      'name': 'Squat',
      'start': '2026-01-05T07:45',
      'end': '2026-01-05T08:15',
    });
    expect(workout.ok, isTrue);
    final dayAfter = DietState.instance.day(DateTime(2026, 1, 5));
    final slot7After = dayAfter.entries
        .where((entry) => entry.slotHour == 7)
        .toList();
    expect(slot7After, hasLength(3));
    expect(
      slot7After.map((entry) => entry.type),
      containsAll([
        DietActivityType.food,
        DietActivityType.rest,
        DietActivityType.workout,
      ]),
    );
    final foodAfter = slot7After.firstWhere(
      (entry) => entry.type == DietActivityType.food,
    );
    expect(foodAfter.calories, 100);
  });

  test('session entries survive DietEntry JSON serialization', () async {
    final result = await tools.run('log_workout', {
      'name': 'Squat',
      'start': '2026-01-05T06:30',
      'end': '2026-01-05T08:15',
    });
    expect(result.ok, isTrue);
    final day = DietState.instance.day(DateTime(2026, 1, 5));
    final entry = day.entries.first;
    expect(entry.sessionId, isNotNull);
    expect(entry.startedAt, DateTime(2026, 1, 5, 6, 30));
    expect(entry.endedAt, DateTime(2026, 1, 5, 8, 15));

    final restored = DietEntry.fromJson(entry.toJson());
    expect(restored.sessionId, entry.sessionId);
    expect(restored.startedAt, entry.startedAt);
    expect(restored.endedAt, entry.endedAt);
    expect(restored.slotHour, entry.slotHour);
    expect(restored.type, entry.type);
  });

  test(
    'different sessions keep separate entries (session isolation)',
    () async {
      final first = await tools.run('log_workout', {
        'name': 'Squat',
        'start': '2026-01-05T06:00',
        'end': '2026-01-05T07:00',
      });
      final second = await tools.run('log_workout', {
        'name': 'Push-up',
        'start': '2026-01-05T06:30',
        'end': '2026-01-05T07:30',
      });
      expect(first.ok, isTrue);
      expect(second.ok, isTrue);
      final firstId = payload(first)['session_id'] as String;
      final secondId = payload(second)['session_id'] as String;
      expect(firstId, isNot(secondId));

      final day = DietState.instance.day(DateTime(2026, 1, 5));
      final ids = day.entries.map((entry) => entry.sessionId).toSet();
      expect(ids, containsAll([firstId, secondId]));
      // Both occupy slot 6; each keeps its own session id.
      final slot6 = day.entries.where((entry) => entry.slotHour == 6).toList();
      expect(slot6, hasLength(2));
      for (final entry in slot6) {
        expect([firstId, secondId], contains(entry.sessionId));
      }
    },
  );

  test('log_workout records target muscle exercises and duration', () async {
    final result = await tools.run('log_workout', {
      'name': 'Chest session',
      'start': '2026-01-05T06:00',
      'end': '2026-01-05T06:45',
      'target_muscle': 'Chest',
      'exercises_performed': 'Bench press, incline press, chest fly',
      'workout_duration_minutes': 45,
    });
    expect(result.ok, isTrue);

    final day = DietState.instance.day(DateTime(2026, 1, 5));
    final entries = day.entries
        .where((entry) => entry.type == DietActivityType.workout)
        .toList();
    expect(entries, isNotEmpty);
    for (final entry in entries) {
      expect(entry.targetMuscle, 'Chest');
      expect(entry.exercisesPerformed, contains('Bench press'));
      expect(entry.exercisesPerformed, contains('incline press'));
      expect(entry.exercisesPerformed, contains('chest fly'));
      expect(entry.workoutDurationMinutes, 45);
    }
    expect(entries.map((entry) => entry.slotHour), [6]);
    expect(payload(result)['target_muscle'], 'Chest');
    expect(payload(result)['exercises_performed'], contains('Bench press'));
    expect(payload(result)['workout_duration_minutes'], 45);

    final dayLog = await tools.run('get_day_log', {'date': '2026-01-05'});
    expect(dayLog.message, contains('target muscle Chest'));
    expect(dayLog.message, contains('exercises Bench press'));
    expect(dayLog.message, contains('duration 45 min'));
  });

  test('log_workout can derive end from explicit workout duration', () async {
    final result = await tools.run('log_workout', {
      'name': 'Chest session',
      'start': '2026-01-05T06:30',
      'target_muscle': 'Chest',
      'exercises_performed': 'Bench press',
      'workout_duration_minutes': 105,
    });
    expect(result.ok, isTrue, reason: result.message);

    final day = DietState.instance.day(DateTime(2026, 1, 5));
    final entries =
        day.entries.where((e) => e.type == DietActivityType.workout).toList()
          ..sort((a, b) => a.slotHour.compareTo(b.slotHour));
    expect(entries.map((e) => e.slotHour), [6, 7, 8]);
    expect(entries.first.startedAt, DateTime(2026, 1, 5, 6, 30));
    expect(entries.first.endedAt, DateTime(2026, 1, 5, 8, 15));
    expect(entries.map((e) => e.workoutDurationMinutes).toSet(), {105});
  });

  test(
    'log_workout splits shared session data across every hourly slot',
    () async {
      final result = await tools.run('log_workout', {
        'name': 'Chest session',
        'start': '2026-01-05T06:30',
        'end': '2026-01-05T08:15',
        'target_muscle': 'Chest',
        'exercises_performed': 'Bench press, incline press, fly',
        'workout_duration_minutes': 105,
      });
      expect(result.ok, isTrue);

      final day = DietState.instance.day(DateTime(2026, 1, 5));
      final entries =
          day.entries.where((e) => e.type == DietActivityType.workout).toList()
            ..sort((a, b) => a.slotHour.compareTo(b.slotHour));
      expect(entries.map((e) => e.slotHour), [6, 7, 8]);
      expect(entries.map((e) => e.createdAt), [
        DateTime(2026, 1, 5, 6),
        DateTime(2026, 1, 5, 7),
        DateTime(2026, 1, 5, 8),
      ]);
      expect(entries.map((e) => e.slotHour).toSet(), hasLength(3));

      final sessionId = entries.first.sessionId;
      expect(sessionId, isNotNull);
      for (final entry in entries) {
        expect(entry.sessionId, sessionId);
        expect(entry.startedAt, DateTime(2026, 1, 5, 6, 30));
        expect(entry.endedAt, DateTime(2026, 1, 5, 8, 15));
        expect(entry.targetMuscle, 'Chest');
        expect(entry.exercisesPerformed, contains('Bench press'));
        expect(entry.workoutDurationMinutes, 105);
      }
    },
  );

  test(
    'log_workout crossing midnight splits slots across both dates',
    () async {
      final result = await tools.run('log_workout', {
        'name': 'Night Run',
        'start': '2026-01-05T23:30',
        'end': '2026-01-06T00:45',
      });
      expect(result.ok, isTrue);
      final data = payload(result);
      final sessionId = data['session_id'] as String;
      expect((data['slot_hours'] as List).cast<int>(), [23, 0]);
      expect((data['slot_days'] as List).cast<String>(), [
        '2026-01-05',
        '2026-01-06',
      ]);

      final day5 = DietState.instance.day(DateTime(2026, 1, 5));
      final day6 = DietState.instance.day(DateTime(2026, 1, 6));
      final first = day5.entries
          .where((entry) => entry.type == DietActivityType.workout)
          .single;
      final second = day6.entries
          .where((entry) => entry.type == DietActivityType.workout)
          .single;
      expect(first.slotHour, 23);
      expect(second.slotHour, 0);
      for (final entry in [first, second]) {
        expect(entry.sessionId, sessionId);
        expect(entry.startedAt, DateTime(2026, 1, 5, 23, 30));
        expect(entry.endedAt, DateTime(2026, 1, 6, 0, 45));
      }
      expect(
        WorkoutState.instance.exerciseLogs.where((log) => log.id == sessionId),
        hasLength(1),
      );
    },
  );

  test(
    'hourly allocation uses half-open intervals at hour boundaries',
    () async {
      final result = await tools.run('log_workout', {
        'name': 'Boundary Session',
        'start': '2026-01-05T06:00',
        'end': '2026-01-05T08:00',
      });
      expect(result.ok, isTrue);
      expect((payload(result)['slot_hours'] as List).cast<int>(), [
        6,
        7,
      ], reason: 'An 08:00 end must not occupy the 08:00 slot.');

      final after = await tools.run('log_workout', {
        'name': 'After Boundary',
        'start': '2026-01-05T08:00',
        'end': '2026-01-05T08:30',
      });
      expect(after.ok, isTrue);
      expect((payload(after)['slot_hours'] as List).cast<int>(), [8]);
      final day = DietState.instance.day(DateTime(2026, 1, 5));
      expect(
        day.entries
            .where(
              (entry) =>
                  entry.slotHour == 7 && entry.type == DietActivityType.workout,
            )
            .length,
        1,
      );
      expect(
        day.entries
            .where(
              (entry) =>
                  entry.slotHour == 8 && entry.type == DietActivityType.workout,
            )
            .length,
        1,
      );
    },
  );

  test('date-only, zero-length and reversed intervals are rejected', () async {
    final dateOnly = await tools.run('log_sleep', {
      'start': '2026-01-05',
      'end': '2026-01-06',
    });
    expect(dateOnly.ok, isFalse);
    expect(dateOnly.message, contains('include both a date and a time'));

    final zeroLength = await tools.run('log_sleep', {
      'start': '2026-01-05T22:00',
      'end': '2026-01-05T22:00',
    });
    expect(zeroLength.ok, isFalse);
    expect(zeroLength.message, contains('"end" must be after "start"'));

    final reversed = await tools.run('log_workout', {
      'name': 'Squat',
      'start': '2026-01-05T08:00',
      'end': '2026-01-05T07:00',
    });
    expect(reversed.ok, isFalse);
    expect(reversed.message, contains('"end" must be after "start"'));

    expect(DietState.instance.day(DateTime(2026, 1, 5)).entries, isEmpty);
    expect(WorkoutState.instance.exerciseLogs, isEmpty);
  });

  test('the same interval is not duplicated without a session id', () async {
    final sleepFirst = await tools.run('log_sleep', {
      'start': '2026-01-05T22:00',
      'end': '2026-01-05T23:30',
    });
    final sleepSecond = await tools.run('log_sleep', {
      'start': '2026-01-05T22:00',
      'end': '2026-01-05T23:30',
    });
    expect(sleepFirst.ok, isTrue);
    expect(sleepSecond.ok, isTrue);
    expect(sleepSecond.message, contains('already logged'));
    expect(
      payload(sleepSecond)['session_id'],
      payload(sleepFirst)['session_id'],
    );

    final workoutFirst = await tools.run('log_workout', {
      'name': 'Squat',
      'start': '2026-01-05T06:30',
      'end': '2026-01-05T08:15',
    });
    final workoutSecond = await tools.run('log_workout', {
      'name': 'Squat',
      'start': '2026-01-05T06:30',
      'end': '2026-01-05T08:15',
    });
    expect(workoutFirst.ok, isTrue);
    expect(workoutSecond.ok, isTrue);
    expect(workoutSecond.message, contains('already logged'));
    expect(
      payload(workoutSecond)['session_id'],
      payload(workoutFirst)['session_id'],
    );

    final day = DietState.instance.day(DateTime(2026, 1, 5));
    expect(
      day.entries.where((entry) => entry.type == DietActivityType.rest).length,
      2,
    );
    expect(
      day.entries
          .where((entry) => entry.type == DietActivityType.workout)
          .length,
      3,
    );
    expect(WorkoutState.instance.exerciseLogs, hasLength(1));
  });

  test(
    'sleep and workout tools are registered and run in both AI modes',
    () async {
      final names = tools.tools.map((tool) => tool.name).toSet();
      expect(names, containsAll(['log_sleep', 'log_workout']));
      for (final tool in tools.tools.where(
        (tool) => tool.name == 'log_sleep' || tool.name == 'log_workout',
      )) {
        expect(tool.allowedModes, containsAll([AiMode.api, AiMode.local]));
      }

      for (final mode in AiMode.values) {
        tools.setContextMode(mode);
        final date = mode == AiMode.api ? '2026-02-01' : '2026-02-02';
        final result = await tools.run('log_sleep', {
          'start': '${date}T22:00',
          'end': '${date}T23:00',
        });
        expect(result.ok, isTrue, reason: 'mode=${mode.name}');
      }

      tools.setContextMode(AiMode.local);
      final workout = await tools.run('log_workout', {
        'name': 'Local Mode Workout',
        'start': '2026-02-03T06:00',
        'end': '2026-02-03T07:00',
      });
      expect(workout.ok, isTrue);
    },
  );

  test('grading counts one workout session and real sleep minutes', () async {
    final workout = await tools.run('log_workout', {
      'name': 'Squat',
      'start': '2026-01-05T06:30',
      'end': '2026-01-05T08:15',
    });
    final sleep = await tools.run('log_sleep', {
      'start': '2026-01-05T22:30',
      'end': '2026-01-06T06:15',
    });
    expect(workout.ok, isTrue);
    expect(sleep.ok, isTrue);
    final sessionId = payload(workout)['session_id'] as String;
    expect(
      WorkoutState.instance.exerciseLogs.where((log) => log.id == sessionId),
      hasLength(1),
    );

    final day5 = DietState.instance.day(DateTime(2026, 1, 5));
    final day6 = DietState.instance.day(DateTime(2026, 1, 6));
    expect(day5.sleepMinutes, 90);
    expect(day6.sleepMinutes, 375);
    expect(day5.sleepMinutes + day6.sleepMinutes, 465);

    final engine = PerformanceGradingEngine();
    final daily5 = engine
        .evaluate(
          date: DateTime(2026, 1, 5),
          workoutLogs: WorkoutState.instance.exerciseLogs,
          dietDays: [day5],
        )
        .scopes
        .first;
    final exercise = daily5.metrics.firstWhere(
      (metric) => metric.metric == PerformanceMetric.exercise,
    );
    // One completed session -> 1 workout/week -> E. Counting its three
    // occupied hourly slots would incorrectly grade it C.
    expect(exercise.grade, 'E');

    final daily6 = engine
        .evaluate(
          date: DateTime(2026, 1, 6),
          workoutLogs: const [],
          dietDays: [day6],
        )
        .scopes
        .first;
    final sleepMetric = daily6.metrics.firstWhere(
      (metric) => metric.metric == PerformanceMetric.sleep,
    );
    // 375 actual minutes = 6.25 h -> B. Counting the seven occupied slots as
    // hours would incorrectly grade it A.
    expect(sleepMetric.grade, 'B');
  });

  test('session entries persist and are isolated by Hive namespace', () async {
    final sleep = await tools.run('log_sleep', {
      'start': '2026-03-01T22:30',
      'end': '2026-03-02T06:15',
    });
    final workout = await tools.run('log_workout', {
      'name': 'Squat',
      'start': '2026-03-01T06:30',
      'end': '2026-03-01T08:15',
    });
    expect(sleep.ok, isTrue);
    expect(workout.ok, isTrue);
    final sleepId = payload(sleep)['session_id'] as String;
    final workoutId = payload(workout)['session_id'] as String;

    final restoredDiet = DietState();
    await restoredDiet.ensureLoaded();
    expect(restoredDiet.entriesForSession(sleepId), hasLength(9));
    expect(restoredDiet.entriesForSession(workoutId), hasLength(3));

    final restoredWorkouts = WorkoutState();
    await restoredWorkouts.ensureLoaded();
    expect(
      restoredWorkouts.exerciseLogs.where((log) => log.id == workoutId),
      hasLength(1),
    );

    // Serialized entries keep the real timestamps and session id.
    final storedDays = LocalStore.instance.readMap(
      'workout_app.diet_state.v1',
    )!;
    final storedDay = storedDays['2026-03-01'] as Map<String, dynamic>;
    final storedEntries = (storedDay['entries'] as List)
        .cast<Map<String, dynamic>>();
    final storedWorkout = storedEntries.firstWhere(
      (entry) => entry['sessionId'] == workoutId,
    );
    expect(
      storedWorkout['startedAt'],
      DateTime(2026, 3, 1, 6, 30).toIso8601String(),
    );
    expect(
      storedWorkout['endedAt'],
      DateTime(2026, 3, 1, 8, 15).toIso8601String(),
    );

    // Another session namespace cannot see the guest session's records.
    LocalStore.instance.setNamespace(LocalStore.newUserNamespace);
    final otherDiet = DietState();
    await otherDiet.ensureLoaded();
    expect(otherDiet.entriesForSession(sleepId), isEmpty);
    final otherWorkouts = WorkoutState();
    await otherWorkouts.reload(withDemoData: false);
    expect(otherWorkouts.exerciseLogs, isEmpty);

    // Switching back restores the guest records.
    LocalStore.instance.setNamespace(LocalStore.guestNamespace);
    final backDiet = DietState();
    await backDiet.ensureLoaded();
    expect(backDiet.entriesForSession(sleepId), hasLength(9));
    final backWorkouts = WorkoutState();
    await backWorkouts.ensureLoaded();
    expect(
      backWorkouts.exerciseLogs.where((log) => log.id == workoutId),
      hasLength(1),
    );
  });

  test('split date and time arguments are accepted', () async {
    final result = await tools.run('log_sleep', {
      'sleep_start_date': '2026-04-05',
      'sleep_start_time': '22:30',
      'sleep_end_date': '2026-04-06',
      'sleep_end_time': '06:15',
    });
    expect(result.ok, isTrue);
    expect((payload(result)['slot_hours'] as List).cast<int>(), hasLength(9));
    final first = DietState.instance
        .day(DateTime(2026, 4, 5))
        .entries
        .where((entry) => entry.type == DietActivityType.rest)
        .firstWhere((entry) => entry.slotHour == 22);
    expect(first.startedAt, DateTime(2026, 4, 5, 22, 30));
    expect(first.endedAt, DateTime(2026, 4, 6, 6, 15));
  });

  test('food entries have default isUserInput false', () async {
    final result = await tools.run('add_food', {
      'slot': 7,
      'name': 'Apple',
      'calories': 50,
      'date': '2026-01-05',
    });
    expect(result.ok, isTrue);
    final day = DietState.instance.day(DateTime(2026, 1, 5));
    final entry = day.entries
        .where((entry) => entry.type == DietActivityType.food)
        .firstWhere((entry) => entry.slotHour == 7);
    expect(entry.isUserInput, isFalse);
  });

  test('food entry isUserInput can be set to true via AI tool', () async {
    final result = await tools.run('add_food', {
      'slot': 7,
      'name': 'User Supplied',
      'calories': 80,
      'date': '2026-01-05',
      'isUserInput': true,
    });
    expect(result.ok, isTrue);
    final day = DietState.instance.day(DateTime(2026, 1, 5));
    final entry = day.entries
        .where((entry) => entry.type == DietActivityType.food)
        .firstWhere((entry) => entry.slotHour == 7);
    expect(entry.isUserInput, isTrue);
  });

  test('food marked_as optional user input is saved and serialized', () async {
    final result = await tools.run('add_food', {
      'slot': 7,
      'name': 'User Supplied',
      'calories': 80,
      'date': '2026-01-05',
      'marked_as': 'This will be based on user input',
    });
    expect(result.ok, isTrue);
    final day = DietState.instance.day(DateTime(2026, 1, 5));
    final entry = day.entries
        .where((entry) => entry.type == DietActivityType.food)
        .firstWhere((entry) => entry.slotHour == 7);
    expect(entry.markedAs, 'This will be based on user input');
    expect(entry.isUserInput, isTrue);

    final restored = DietEntry.fromJson(entry.toJson());
    expect(restored.markedAs, 'This will be based on user input');
    expect(restored.isUserInput, isTrue);
  });

  test('food entry isUserInput preserved when updating calories', () async {
    await tools.run('add_food', {
      'slot': 7,
      'name': 'Test Food',
      'calories': 50,
      'date': '2026-01-05',
      'isUserInput': true,
    });
    final result = await tools.run('set_food_calories', {
      'slot': 7,
      'name': 'Test Food',
      'calories': 60,
    });
    expect(result.ok, isTrue);
    final day = DietState.instance.day(DateTime(2026, 1, 5));
    final entry = day.entries
        .where((entry) => entry.type == DietActivityType.food)
        .firstWhere((entry) => entry.slotHour == 7);
    expect(entry.isUserInput, isTrue);
    expect(entry.calories, 60);
  });

  test('backward compatibility: existing entries without isUserInput treated as false', () async {
    // Create an entry using the old format (without isUserInput field)
    await tools.run('add_food', {
      'slot': 7,
      'name': 'Legacy Food',
      'calories': 70,
      'date': '2026-01-05',
    });
    final day = DietState.instance.day(DateTime(2026, 1, 5));
    final entry = day.entries
        .where((entry) => entry.type == DietActivityType.food)
        .firstWhere((entry) => entry.slotHour == 7);
    // Old entries should have isUserInput defaulting to false
    expect(entry.isUserInput, isFalse);
  });

  test('move_food preserves isUserInput flag', () async {
    await tools.run('add_food', {
      'slot': 7,
      'name': 'Moved Food',
      'calories': 90,
      'date': '2026-01-05',
      'isUserInput': true,
    });
    final result = await tools.run('move_food', {
      'from_slot': 7,
      'to_slot': 8,
      'name': 'Moved Food',
      'date': '2026-01-05',
    });
    expect(result.ok, isTrue);
    final day = DietState.instance.day(DateTime(2026, 1, 5));
    final slot7 = day.entries.where((entry) => entry.slotHour == 7).toList();
    final slot8 = day.entries.where((entry) => entry.slotHour == 8).toList();
    // Find the moved entry in slot 8
    final movedEntry = slot8.firstWhere((entry) => entry.label == 'Moved Food');
    expect(movedEntry.isUserInput, isTrue);
    // Slot 7 should no longer have this entry
    expect(slot7.any((entry) => entry.label == 'Moved Food'), isFalse);
  });

  test(
    'add_food with waterMl records a water entry in the hourly slot',
    () async {
      final result = await tools.run('add_food', {
        'slot': 9,
        'name': 'Water',
        'waterMl': 200,
        'date': '2026-01-05',
      });
      expect(result.ok, isTrue);
      expect(result.message, contains('200 ml water'));
      final day = DietState.instance.day(DateTime(2026, 1, 5));
      final waterEntries = day.entries
          .where((entry) => entry.type == DietActivityType.water)
          .toList();
      expect(waterEntries, hasLength(1));
      expect(waterEntries.single.slotHour, 9);
      expect(waterEntries.single.waterMl, 200);
      expect(waterEntries.single.calories, 0);
      expect(day.waterConsumedMl, 200);
    },
  );

  test(
    'get_performance_grade reports Not Recorded when nothing is logged',
    () async {
      final result = await tools.run('get_performance_grade', {
        'date': '2026-01-05',
      });
      expect(result.ok, isTrue);
      final data = payload(result);
      final daily = (data['scopes'] as List).firstWhere(
        (s) => s['scope'] == 'daily',
      );
      final metrics = (daily['metrics'] as List).cast<Map<String, dynamic>>();
      final byMetric = <String, Map<String, dynamic>>{
        for (final m in metrics) m['metric'] as String: m,
      };
      expect(byMetric['exercise']!['grade'], 'Not Recorded');
      expect(byMetric['dietCalories']!['grade'], 'Not Recorded');
      expect(byMetric['dietWater']!['grade'], 'Not Recorded');
      expect(byMetric['sleep']!['grade'], 'Not Recorded');
    },
  );

  test('get_performance_grade uses actual recorded data and unique sessions', () async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    String tf(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}T${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    final start630 = tf(today.add(const Duration(hours: 6, minutes: 30)));
    final end815 = tf(today.add(const Duration(hours: 8, minutes: 15)));
    final start2230 = tf(today.add(const Duration(hours: 22, minutes: 30)));
    final endNext = tf(
      today.add(const Duration(days: 1, hours: 6, minutes: 15)),
    );

    await tools.run('log_workout', {
      'name': 'Squat',
      'start': start630,
      'end': end815,
    });
    await tools.run('log_sleep', {'start': start2230, 'end': endNext});
    await tools.run('add_food', {'slot': 9, 'name': 'Banana', 'calories': 105});
    await tools.run('add_food', {'slot': 9, 'name': 'Water', 'waterMl': 500});

    // Omit the date so the engine evaluates today, matching the
    // DateTime.now() createdAt of the entries just recorded.
    final result = await tools.run(
      'get_performance_grade',
      <String, dynamic>{},
    );
    expect(result.ok, isTrue);
    expect(result.message, startsWith('OK:'));
    final data = payload(result);
    final daily = (data['scopes'] as List).firstWhere(
      (s) => s['scope'] == 'daily',
    );
    final metrics = (daily['metrics'] as List).cast<Map<String, dynamic>>();
    final byMetric = <String, Map<String, dynamic>>{
      for (final m in metrics) m['metric'] as String: m,
    };
    // One unique completed session -> 1 workout/week -> E (not C from 3 slots).
    expect(byMetric['exercise']!['grade'], 'E');
    // Calories graded independently from water.
    expect(byMetric['dietCalories']!['grade'], isNot('Not Recorded'));
    expect(byMetric['dietWater']!['grade'], isNot('Not Recorded'));
    // Sleep recorded for today.
    expect(byMetric['sleep']!['grade'], isNot('Not Recorded'));
  });

  test('get_performance_grade applies revised thresholds independently to calories and water', () async {
    // Calories 1800/2000 = 90% -> B (revised 81-90). Water 2000/2500 = 80% -> C (revised 71-80).
    await tools.run('add_food', {
      'slot': 8,
      'name': 'Breakfast',
      'calories': 1800,
    });
    await tools.run('add_food', {'slot': 8, 'name': 'Water', 'waterMl': 2000});

    // Omit the date so the engine evaluates today, matching createdAt.
    final result = await tools.run(
      'get_performance_grade',
      <String, dynamic>{},
    );
    expect(result.ok, isTrue);
    final data = payload(result);
    final daily = (data['scopes'] as List).firstWhere(
      (s) => s['scope'] == 'daily',
    );
    final metrics = (daily['metrics'] as List).cast<Map<String, dynamic>>();
    final byMetric = <String, Map<String, dynamic>>{
      for (final m in metrics) m['metric'] as String: m,
    };
    expect(byMetric['dietCalories']!['grade'], 'B');
    expect(byMetric['dietWater']!['grade'], 'C');
    expect(byMetric['dietCalories']!['achievementPercent'], 90.0);
    expect(byMetric['dietWater']!['achievementPercent'], 80.0);
  });
}
