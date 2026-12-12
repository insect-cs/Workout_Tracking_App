import '../models/diet_models.dart';
import '../models/workout_models.dart';
import '../state/diet_state.dart';
import '../state/workout_state.dart';

/// Grade label reported for a metric that has no stored records in a scope.
const String kNotRecorded = 'Not Recorded';

/// Performance window scope: daily, weekly, monthly or yearly.
enum PerformanceScope { daily, weekly, monthly, yearly }

/// A graded metric: exercise load, diet calories, diet water or sleep.
enum PerformanceMetric { exercise, dietCalories, dietWater, sleep }

/// Result of grading one metric for one performance scope.
class PerformanceMetricResult {
  const PerformanceMetricResult({
    required this.metric,
    required this.grade,
    this.achievementPercent,
    this.actual,
    this.target,
    this.value,
    this.averageHours,
  });

  final PerformanceMetric metric;
  final String grade;
  final double? achievementPercent;

  /// Diet metrics: the aggregated actual sum for the scope window.
  /// Null when the scope has no targets recorded (Not Recorded).
  final int? actual;

  /// Diet metrics: the aggregated target sum for the scope window.
  final int? target;

  /// Exercise metric: the number of completed workout sessions in the
  /// scope window (null when none were recorded).
  final int? value;

  /// Sleep metric: average sleep hours per day in the scope window (null when
  /// no rest entry was recorded).
  final double? averageHours;
}

/// Results for one scope (daily/weekly/monthly/yearly).
class PerformanceScopeResult {
  const PerformanceScopeResult({required this.scope, required this.metrics});

  final PerformanceScope scope;
  final List<PerformanceMetricResult> metrics;
}

/// Full performance report: the daily, weekly, monthly and yearly scopes.
class PerformanceReport {
  const PerformanceReport({required this.evaluatedAt, required this.scopes});

  final DateTime evaluatedAt;
  final List<PerformanceScopeResult> scopes;
}

/// Centralized Performance Grading Engine.
/// All grading rules live here (pure Dart) and are applied to stored records
/// through [evaluate]. Missing records are reported as [kNotRecorded],
/// never as an automatic 'F'.
class PerformanceGradingEngine {
  // ── Exercise rules ────────────────────────────────────────────────────
  /// Grade a workout rate (completed workouts per week):
  /// >=6 workouts/week = A; 5 = B; 4 or 3 = C; 2 = D; 1 = E; 0 = F.
  static String gradeExercise(num workoutsPerWeek) {
    if (workoutsPerWeek >= 6) return 'A';
    if (workoutsPerWeek >= 5) return 'B';
    if (workoutsPerWeek >= 3) return 'C';
    if (workoutsPerWeek >= 2) return 'D';
    if (workoutsPerWeek >= 1) return 'E';
    return 'F';
  }

  // ── Diet rules ────────────────────────────────────────────────────────
  /// Grade a diet achievement percentage (actual / target * 100):
  /// Revised thresholds: 91-100% = A; 81-90% = B; 71-80% = C;
  /// 51-70% = D; 31-50% = E; 0-30% = F. Values above 100% are A.
  /// The comparison uses the unrounded percentage, so 30.5 stays in the
  /// 'F' band (the 30% boundary is explicit: nothing below 31% is graded
  /// E or better).
  static String gradeDiet(num achievementPercent) {
    if (achievementPercent >= 91) return 'A';
    if (achievementPercent >= 81) return 'B';
    if (achievementPercent >= 71) return 'C';
    if (achievementPercent >= 51) return 'D';
    if (achievementPercent >= 31) return 'E';
    return 'F';
  }

  /// Grade a calorie metric from actual and target values
  /// (achievement = actual / target * 100%).
  static String gradeDietCalories(int actual, int target) {
    if (target <= 0) return kNotRecorded;
    return gradeDiet((actual * 100.0) / target);
  }

  /// Grade a water metric from actual and target values
  /// (achievement = actual / target * 100%).
  static String gradeDietWater(int actual, int target) {
    if (target <= 0) return kNotRecorded;
    return gradeDiet((actual * 100.0) / target);
  }

  // ── Sleep rules ───────────────────────────────────────────────────────
  /// Grade a sleep duration in hours: 7-8+ hrs = A; 6-6.99 = B; 5-5.99 = C;
  /// 4-4.99 = D; below 4 = F.
  static String gradeSleep(num sleepHours) {
    if (sleepHours >= 7) return 'A';
    if (sleepHours >= 6) return 'B';
    if (sleepHours >= 5) return 'C';
    if (sleepHours >= 4) return 'D';
    return 'F';
  }

  /// Grade a sleep duration in minutes (converted to hours).
  static String gradeSleepMinutes(int sleepMinutes) {
    return gradeSleep(sleepMinutes / 60.0);
  }

  // ── Record-based evaluation ───────────────────────────────────────────
  /// Evaluates the daily, weekly, monthly and yearly performance for [date]
  /// (defaults to today) from the stored records: completed workout sessions
  /// ([workoutLogs], dated by their timestamp) and diet days ([dietDays]).
  ///
  /// When [workoutLogs] or [dietDays] is omitted, the app's stored records
  /// (WorkoutState exercise logs and DietState diet days) are used.
  ///
  /// This method ensures:
  /// - Exercise grading uses unique completed workout sessions (deduplicated by
  ///   session ID to avoid double-counting hourly slot entries)
  /// - Sleep grading uses actual sleep start/end timestamps from DietEntry
  /// - Calories and water are graded independently using revised thresholds
  /// - Hourly slot entries are never counted as separate workouts or sleep sessions
  PerformanceReport evaluate({
    DateTime? date,
    List<WorkoutSessionLog>? workoutLogs,
    List<DietDay>? dietDays,
  }) {
    final referenceDate = date ?? DateTime.now();

    // Use app's stored records if not provided
    final logs = workoutLogs ?? WorkoutState.instance.exerciseLogs;
    final days = dietDays ?? DietState.instance.daySnapshots.map((item) => item.day).toList();

    // Collect unique workout session IDs that have been completed
    final completedSessionIds = <String>{};
    for (final log in logs) {
      completedSessionIds.add(log.id);
    }

    final scopes = <PerformanceScopeResult>[];
    for (final scope in PerformanceScope.values) {
      scopes.add(_evaluateScope(scope, referenceDate, logs, days, completedSessionIds));
    }
    return PerformanceReport(evaluatedAt: referenceDate, scopes: scopes);
  }
}

// ── Top-level convenience functions ────────────────────────────────────
// These mirror the static rules on [PerformanceGradingEngine] so callers can
// use either style.

String gradeExercise(num workoutsPerWeek) => PerformanceGradingEngine.gradeExercise(workoutsPerWeek);

String gradeExerciseWorkoutsPerWeek(num workoutsPerWeek) => PerformanceGradingEngine.gradeExercise(workoutsPerWeek);

String exerciseGrade(num workoutsPerWeek) => PerformanceGradingEngine.gradeExercise(workoutsPerWeek);

String gradeDiet(num achievementPercent) => PerformanceGradingEngine.gradeDiet(achievementPercent);

String gradeDietPercent(num achievementPercent) => PerformanceGradingEngine.gradeDiet(achievementPercent);

String gradeDietAchievement(num achievementPercent) => PerformanceGradingEngine.gradeDiet(achievementPercent);

String dietGrade(num achievementPercent) => PerformanceGradingEngine.gradeDiet(achievementPercent);

String gradeDietCalories(int actual, int target) => PerformanceGradingEngine.gradeDietCalories(actual, target);

String gradeDietWater(int actual, int target) => PerformanceGradingEngine.gradeDietWater(actual, target);

String gradeSleep(num sleepHours) => PerformanceGradingEngine.gradeSleep(sleepHours);

String gradeSleepHours(num sleepHours) => PerformanceGradingEngine.gradeSleep(sleepHours);

String sleepGrade(num sleepHours) => PerformanceGradingEngine.gradeSleep(sleepHours);

String gradeSleepMinutes(int sleepMinutes) => PerformanceGradingEngine.gradeSleepMinutes(sleepMinutes);

// ── Record-based evaluation helpers ──────────────────────────────────
PerformanceScopeResult _evaluateScope(
  PerformanceScope scope,
  DateTime date,
  List<WorkoutSessionLog> workoutLogs,
  List<DietDay> dietDays,
  Set<String> completedSessionIds,
) {
  final start = _scopeStartDate(scope, date);
  final end = _scopeEndDate(scope, date);

  // Exercise: count unique completed workout sessions by session ID so hourly
  // slot entries and duplicate log lines are never counted as separate
  // workouts. [completedSessionIds] holds the distinct session IDs observed
  // across all supplied logs.
  final uniqueSessionIds = <String>{};
  var workoutCount = 0;
  for (final log in workoutLogs) {
    final workoutDay = _dayOf(log.timestamp);
    if (!_inWindow(workoutDay, start, end)) continue;
    if (uniqueSessionIds.contains(log.id)) continue;
    uniqueSessionIds.add(log.id);
    workoutCount++;
  }

  String exerciseGrade;
  if (workoutCount == 0) {
    exerciseGrade = kNotRecorded;
  } else {
    final weeks = _countWeeksInWindow(start, end);
    exerciseGrade = PerformanceGradingEngine.gradeExercise(workoutCount / weeks);
  }

  // Diet: aggregate actuals and targets over the diet days in the window.
  var caloriesActual = 0;
  var caloriesTarget = 0;
  var waterActual = 0;
  var waterTarget = 0;
  var sleepTotalMinutes = 0;
  var hasSleep = false;
  var totalDaysInWindow = end.difference(start).inDays + 1;
  for (final day in dietDays) {
    final dayDate = _dayOfDietDay(day);
    if (dayDate == null || !_inWindow(dayDate, start, end)) continue;
    caloriesActual += day.caloriesConsumed;
    caloriesTarget += day.calorieGoal;
    waterActual += day.waterConsumedMl;
    waterTarget += day.waterGoalMl;
    final restEntries = day.entries.where((entry) => entry.type == DietActivityType.rest).toList();
    if (restEntries.isNotEmpty) {
      hasSleep = true;
      for (final entry in restEntries) {
        sleepTotalMinutes += entry.sleepMinutes;
      }
    }
  }

  // Calorie grade using revised thresholds.
  String calorieGrade;
  double? caloriePercent;
  if (caloriesTarget <= 0) {
    calorieGrade = kNotRecorded;
  } else {
    caloriePercent = (caloriesActual * 100.0) / caloriesTarget;
    calorieGrade = PerformanceGradingEngine.gradeDiet(caloriePercent);
  }

  // Water grade using revised thresholds.
  String waterGrade;
  double? waterPercent;
  if (waterTarget <= 0) {
    waterGrade = kNotRecorded;
  } else {
    waterPercent = (waterActual * 100.0) / waterTarget;
    waterGrade = PerformanceGradingEngine.gradeDiet(waterPercent);
  }

  // Sleep: average daily sleep duration over the days in the window
  // (days without a sleep record contribute 0).
  String sleepGrade;
  double? averageSleepHours;
  if (!hasSleep || sleepTotalMinutes == 0) {
    sleepGrade = kNotRecorded;
  } else {
    averageSleepHours = sleepTotalMinutes / totalDaysInWindow / 60.0;
    sleepGrade = PerformanceGradingEngine.gradeSleep(averageSleepHours);
  }

  return PerformanceScopeResult(
    scope: scope,
    metrics: <PerformanceMetricResult>[
      PerformanceMetricResult(
        metric: PerformanceMetric.exercise,
        grade: exerciseGrade,
        value: workoutCount > 0 ? workoutCount : null,
      ),
      PerformanceMetricResult(
        metric: PerformanceMetric.dietCalories,
        grade: calorieGrade,
        achievementPercent: caloriePercent,
        actual: caloriesTarget > 0 ? caloriesActual : null,
        target: caloriesTarget > 0 ? caloriesTarget : null,
      ),
      PerformanceMetricResult(
        metric: PerformanceMetric.dietWater,
        grade: waterGrade,
        achievementPercent: waterPercent,
        actual: waterTarget > 0 ? waterActual : null,
        target: waterTarget > 0 ? waterTarget : null,
      ),
      PerformanceMetricResult(
        metric: PerformanceMetric.sleep,
        grade: sleepGrade,
        averageHours: averageSleepHours,
      ),
    ],
  );
}

/// Date of the day a diet day belongs to: the earliest entry date.
DateTime? _dayOfDietDay(DietDay day) {
  DateTime? earliest;
  for (final entry in day.entries) {
    final entryDay = _dayOf(entry.createdAt);
    if (earliest == null || entryDay.isBefore(earliest)) {
      earliest = entryDay;
    }
  }
  return earliest;
}

bool _inWindow(DateTime day, DateTime start, DateTime end) =>
    !day.isBefore(start) && !day.isAfter(end);

// ── Date / scope helpers ───────────────────────────────────────────────

DateTime _dayOf(DateTime date) => DateTime(date.year, date.month, date.day);

DateTime _weekStartOf(DateTime date) {
  final day = _dayOf(date);
  return DateTime(day.year, day.month, day.day - (day.weekday - 1));
}

DateTime _scopeStartDate(PerformanceScope scope, DateTime date) {
  if (scope == PerformanceScope.daily) {
    return _dayOf(date);
  }
  if (scope == PerformanceScope.weekly) {
    return _weekStartOf(date);
  }
  if (scope == PerformanceScope.monthly) {
    return DateTime(date.year, date.month, 1);
  }
  return DateTime(date.year, 1, 1);
}

DateTime _lastDayOfMonth(DateTime monthStart) {
  var next = _dayOf(monthStart).add(Duration(days: 1));
  while (next.month == monthStart.month && next.year == monthStart.year) {
    next = next.add(Duration(days: 1));
  }
  return next.subtract(Duration(days: 1));
}

DateTime _scopeEndDate(PerformanceScope scope, DateTime date) {
  if (scope == PerformanceScope.daily) {
    return _dayOf(date);
  }
  if (scope == PerformanceScope.weekly) {
    final start = _scopeStartDate(scope, date);
    return start.add(Duration(days: 6));
  }
  if (scope == PerformanceScope.monthly) {
    return _lastDayOfMonth(_scopeStartDate(scope, date));
  }
  return DateTime(date.year + 1, 1, 1).subtract(Duration(days: 1));
}

/// Number of (Monday-based) weeks that overlap [start]-[end].
int _countWeeksInWindow(DateTime start, DateTime end) {
  final weeks = <DateTime>{};
  var current = _dayOf(start);
  while (!current.isAfter(end)) {
    weeks.add(_weekStartOf(current));
    current = current.add(Duration(days: 1));
  }
  return weeks.length;
}