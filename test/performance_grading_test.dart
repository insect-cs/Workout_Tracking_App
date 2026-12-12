import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/models/diet_models.dart';
import 'package:workout_app/models/workout_models.dart';
import 'package:workout_app/services/performance_grading_engine.dart';

WorkoutSessionLog logAt(DateTime date, {String id = 'log'}) => WorkoutSessionLog(
      id: id,
      exerciseName: 'Squat',
      category: 'Legs',
      timestamp: date,
      totalDurationSeconds: 300,
      sets: const <ExerciseSetLog>[],
    );

DietDay dayAt(
  DateTime date, {
  int calories = 0,
  int waterMl = 0,
  int sleepMinutes = 0,
  int calorieGoal = 2000,
  int waterGoalMl = 2500,
}) {
  final entries = <DietEntry>[];
  if (calories > 0) {
    entries.add(DietEntry(
      id: 'f-$date',
      slotHour: 9,
      type: DietActivityType.food,
      label: 'Food',
      detail: '',
      calories: calories,
      createdAt: date,
    ));
  }
  if (waterMl > 0) {
    entries.add(DietEntry(
      id: 'w-$date',
      slotHour: 10,
      type: DietActivityType.water,
      label: 'Water',
      detail: '',
      waterMl: waterMl,
      createdAt: date,
    ));
  }
  if (sleepMinutes > 0) {
    entries.add(DietEntry(
      id: 'r-$date',
      slotHour: 22,
      type: DietActivityType.rest,
      label: 'Sleep',
      detail: '',
      sleepMinutes: sleepMinutes,
      createdAt: date,
    ));
  }
  return DietDay(
    calorieGoal: calorieGoal,
    waterGoalMl: waterGoalMl,
    restGoalMinutes: 8 * 60,
    entries: entries,
  );
}

void main() {
  group('exercise grade boundaries', () {
    test('workouts per week thresholds', () {
      expect(gradeExercise(0), 'F');
      expect(gradeExercise(1), 'E');
      expect(gradeExercise(2), 'D');
      expect(gradeExercise(3), 'C');
      expect(gradeExercise(4), 'C');
      expect(gradeExercise(5), 'B');
      expect(gradeExercise(6), 'A');
      expect(gradeExercise(7), 'A');
    });

    test('exercise grade boundaries static engine API agrees', () {
      expect(PerformanceGradingEngine.gradeExercise(0), 'F');
      expect(PerformanceGradingEngine.gradeExercise(1), 'E');
      expect(PerformanceGradingEngine.gradeExercise(6), 'A');
      expect(PerformanceGradingEngine.gradeExercise(7), 'A');
    });
  });

  group('diet grade boundaries', () {
    test('achievement percent thresholds', () {
      expect(gradeDiet(0), 'F');
      expect(gradeDiet(20), 'F');
      expect(gradeDiet(21), 'F'); // 0-30% = F (revised)
      expect(gradeDiet(30), 'F');
      expect(gradeDiet(31), 'E'); // 31-50% = E (revised)
      expect(gradeDiet(40), 'E');
      expect(gradeDiet(50), 'E');
      expect(gradeDiet(51), 'D'); // 51-70% = D (revised)
      expect(gradeDiet(60), 'D');
      expect(gradeDiet(70), 'D');
      expect(gradeDiet(71), 'C'); // 71-80% = C (revised)
      expect(gradeDiet(80), 'C');
      expect(gradeDiet(81), 'B'); // 81-90% = B (revised)
      expect(gradeDiet(90), 'B');
      expect(gradeDiet(91), 'A'); // 91-100% = A
      expect(gradeDiet(100), 'A');
      expect(gradeDiet(101), 'A');
    });

    test('unrounded percentages decide the grade', () {
      expect(gradeDiet(20.5), 'F');
      expect(gradeDiet(90.5), 'B');
      expect(gradeDiet(0.5), 'F');
    });

    test('calories use actual / target', () {
      expect(gradeDietCalories(2000, 2000), 'A'); // 100%
      expect(gradeDietCalories(1820, 2000), 'A'); // 91%
      expect(gradeDietCalories(1819, 2000), 'B'); // 90.95%
      expect(gradeDietCalories(1220, 2000), 'D'); // 61% -> D (revised 51-70)
      expect(gradeDietCalories(1000, 2000), 'E'); // 50% -> E (revised 31-50)
      expect(gradeDietCalories(800, 2000), 'E'); // 40%
      expect(gradeDietCalories(200, 2000), 'F'); // 10%
    });

    test('water use actual / target', () {
      expect(gradeDietWater(2500, 2500), 'A'); // 100%
      expect(gradeDietWater(2250, 2500), 'B'); // 90%
      expect(gradeDietWater(1500, 2500), 'D'); // 60%
      expect(gradeDietWater(1000, 2500), 'E'); // 40%
      expect(gradeDietWater(500, 2500), 'F'); // 20%
    });
  });

  group('sleep grade boundaries', () {
    test('sleep grade boundaries hours thresholds', () {
      expect(gradeSleep(3.99), 'F');
      expect(gradeSleep(4), 'D');
      expect(gradeSleep(4.99), 'D');
      expect(gradeSleep(5), 'C');
      expect(gradeSleep(5.99), 'C');
      expect(gradeSleep(6), 'B');
      expect(gradeSleep(6.99), 'B');
      expect(gradeSleep(7), 'A');
      expect(gradeSleep(8), 'A');
      expect(gradeSleep(8.01), 'A');
    });

    test('sleep grade boundaries minutes thresholds', () {
      expect(gradeSleepMinutes(239), 'F');
      expect(gradeSleepMinutes(240), 'D'); // 4 hours
      expect(gradeSleepMinutes(299), 'D'); // 4.98 hours
      expect(gradeSleepMinutes(300), 'C'); // 5 hours
      expect(gradeSleepMinutes(359), 'C'); // 5.98 hours
      expect(gradeSleepMinutes(360), 'B'); // 6 hours
      expect(gradeSleepMinutes(419), 'B'); // 6.98 hours
      expect(gradeSleepMinutes(420), 'A'); // 7 hours
      expect(gradeSleepMinutes(480), 'A'); // 8 hours
    });
  });

  group('missing records report Not Recorded', () {
    test('missing records report Not Recorded', () {
      final report = PerformanceGradingEngine().evaluate(
        date: DateTime(2026, 1, 5),
        workoutLogs: const <WorkoutSessionLog>[],
        dietDays: const <DietDay>[],
      );

      // Exercise: no workouts -> Not Recorded
      expect(report.scopes[0].metrics.first.grade, 'Not Recorded');

      // Diet calories: no target -> Not Recorded
      expect(report.scopes[0].metrics[1].grade, 'Not Recorded');

      // Diet water: no target -> Not Recorded
      expect(report.scopes[0].metrics[2].grade, 'Not Recorded');

      // Sleep: no rest entries -> Not Recorded
      expect(report.scopes[0].metrics[3].grade, 'Not Recorded');
    });
  });

  group('daily scope grades diet from the day records', () {
    test('daily scope grades diet from the day records', () {
      final monday = DateTime(2026, 1, 5);
      final day = dayAt(
        monday,
        calories: 1800,
        waterMl: 2000,
        calorieGoal: 2000,
        waterGoalMl: 2500,
      );
      final report = PerformanceGradingEngine().evaluate(
        date: monday,
        workoutLogs: const <WorkoutSessionLog>[],
        dietDays: <DietDay>[day],
      );

      final daily = report.scopes[0];

      // Calories: 1800/2000 = 90% -> B (original thresholds: 81-90% = B)
      expect(daily.metrics[1].grade, 'B');

      // Water: 2000/2500 = 80% -> C (original thresholds: 61-80% = C)
      expect(daily.metrics[2].grade, 'C');
    });
  });

  group('weekly scope aggregates diet across the week', () {
    test('weekly scope aggregates diet across the week', () {
      final monday = DateTime(2026, 1, 5);
      final days = List.generate(7, (index) => dayAt(
        monday.add(Duration(days: index)),
        calories: 1800,
        waterMl: 2000,
        calorieGoal: 2000,
        waterGoalMl: 2500,
      ));
      final report = PerformanceGradingEngine().evaluate(
        date: monday,
        workoutLogs: const <WorkoutSessionLog>[],
        dietDays: days,
      );

      final weekly = report.scopes[1];

      // Calories: 7 * 1800 / (7 * 2000) = 90% -> B
      expect(weekly.metrics[1].grade, 'B');

      // Water: 7 * 2000 / (7 * 2500) = 80% -> C
      expect(weekly.metrics[2].grade, 'C');
    });
  });

  group('sleep grade uses the average daily sleep duration', () {
    test('sleep grade uses the average daily sleep duration', () {
      final monday = DateTime(2026, 1, 5);
      final days = List.generate(7, (index) => dayAt(
        monday.add(Duration(days: index)),
        sleepMinutes: 480,
      ));
      final report = PerformanceGradingEngine().evaluate(
        date: monday,
        workoutLogs: const <WorkoutSessionLog>[],
        dietDays: days,
      );

      final weekly = report.scopes[1];
      final byMetric = <PerformanceMetric, PerformanceMetricResult>{
        for (final metric in weekly.metrics) metric.metric: metric,
      };
      // Average daily sleep = 480 minutes = 8 hours -> A (the week has 7
      // days, each with the same 8h).
      expect(byMetric[PerformanceMetric.sleep]!.grade, 'A');
      expect(
        byMetric[PerformanceMetric.sleep]!.averageHours,
        closeTo(8.0, 0.001),
      );
    });
  });

  group('sleep average divides by the days in the scope window', () {
    test('sleep average divides by the days in the scope window', () {
      final monday = DateTime(2026, 1, 5);
      final days = List.generate(
        2,
        (index) => dayAt(monday.add(Duration(days: index)), sleepMinutes: 480),
      );
      final report = PerformanceGradingEngine().evaluate(
        date: monday,
        workoutLogs: const <WorkoutSessionLog>[],
        dietDays: days,
      );

      final weekly = report.scopes[1];
      final byMetric = <PerformanceMetric, PerformanceMetricResult>{
        for (final metric in weekly.metrics) metric.metric: metric,
      };
      // 2 recorded days of 8h in a 7-day window: average = 960/7 min
      // ≈ 2.29 hours -> below 4 hours -> F.
      expect(byMetric[PerformanceMetric.sleep]!.grade, 'F');
    });
  });

  group('exercise grade for weekly and monthly scopes uses the per-week average', () {
    test('exercise grade for weekly and monthly scopes uses the per-week average', () {
      final monday = DateTime(2026, 1, 5);
      final logs = List<WorkoutSessionLog>.generate(
        6,
        (index) => logAt(monday, id: 'log$index'),
        growable: false,
      );
      final report = PerformanceGradingEngine().evaluate(
        date: monday,
        workoutLogs: logs,
        dietDays: const <DietDay>[],
      );

      final daily = report.scopes[0];
      final dailyExercise = daily.metrics.firstWhere(
        (metric) => metric.metric == PerformanceMetric.exercise,
      );
      // 6 workouts in one day -> 6 per week -> A.
      expect(dailyExercise.grade, 'A');

      final weekly = report.scopes[1];
      final weeklyExercise = weekly.metrics.firstWhere(
        (metric) => metric.metric == PerformanceMetric.exercise,
      );
      // 6 workouts in one week -> 6 per week -> A.
      expect(weeklyExercise.grade, 'A');

      final monthly = report.scopes[2];
      final monthlyExercise = monthly.metrics.firstWhere(
        (metric) => metric.metric == PerformanceMetric.exercise,
      );
      // 6 workouts over ~5 weeks -> 1.2 per week -> E (>=1, <2).
      expect(monthlyExercise.grade, 'E');

      final yearly = report.scopes[3];
      final yearlyExercise = yearly.metrics.firstWhere(
        (metric) => metric.metric == PerformanceMetric.exercise,
      );
      // 6 workouts over ~53 weeks -> below 1 per week -> F.
      expect(yearlyExercise.grade, 'F');
    });
  });
}