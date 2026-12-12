import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/models/diet_models.dart';
import 'package:workout_app/models/workout_models.dart';
import 'package:workout_app/services/diet_export_service.dart';
import 'package:workout_app/services/export_charts.dart';
import 'package:workout_app/services/export_service.dart';

ExportData _workoutData() => ExportData(
  timeframe: 'Weekly',
  overallPoints: const [
    (label: 'Week 1', value: 100.0),
    (label: 'Week 2', value: 200.0),
  ],
  categoryPoints: const [
    (
      category: 'Chest',
      volume: 100.0,
      percentage: 50.0,
      sessionCount: 1,
      durationSeconds: 1800,
    ),
    (
      category: 'Back',
      volume: 100.0,
      percentage: 50.0,
      sessionCount: 1,
      durationSeconds: 1800,
    ),
  ],
  sessions: [
    WorkoutSessionLog(
      id: 'log-1',
      exerciseName: 'Bench Press',
      category: 'Chest',
      timestamp: DateTime(2026, 1, 5),
      totalDurationSeconds: 1800,
      sets: [
        ExerciseSetLog(
          setNumber: 1,
          weight: 40,
          reps: 10,
          durationSeconds: 40,
          completedAt: DateTime(2026, 1, 5),
        ),
      ],
    ),
  ],
);

DietSummary _dietSummary() => DietSummary(
  generatedAt: DateTime(2026, 1, 5),
  scope: 'All activities up to now',
  weekCalorieGoal: 14000,
  weekWaterGoalMl: 17500,
  days: [
    DietSummaryDay(
      date: DateTime(2026, 1, 5),
      calorieGoal: 2000,
      waterGoalMl: 2500,
      caloriesConsumed: 1000,
      waterConsumedMl: 1250,
      sleepMinutes: 240,
      activityCount: 2,
    ),
  ],
  entries: const [],
);

void main() {
  test('sparklines render proportions as ten-cell bars', () {
    expect(ExportCharts.sparklineRatio(0.5), '█████░░░░░');
    expect(ExportCharts.sparkline(10, 20), '█████░░░░░');
    expect(ExportCharts.sparkline(10, 0), '░░░░░░░░░░');
    expect(ExportCharts.sparklineRatio(2), '██████████');
  });

  test('workout CSV keeps existing tables and adds graph data', () {
    final csv = ExportService.buildCsv(_workoutData());
    expect(csv, contains('Workout Progress Export'));
    expect(csv, contains('OVERALL EXERCISE PROGRESS'));
    expect(csv, contains('CATEGORY-WISE DISTRIBUTION'));
    expect(csv, contains('SESSION SET DETAIL'));
    expect(csv, contains('GRAPH DATA'));
    expect(csv, contains('█████░░░░░'));
    expect(csv, contains('Share bar'));
  });

  test('diet CSV keeps existing tables and adds graph data', () {
    final csv = DietExportService.buildCsv(_dietSummary());
    expect(csv, contains('Diet Summary Export'));
    expect(csv, contains('DAILY BREAKDOWN'));
    expect(csv, contains('GRAPH DATA'));
    expect(csv, contains('Calorie count (kcal)'));
    expect(csv, contains('Water count (ml)'));
    expect(csv, contains('Sleep count (hours)'));
    expect(csv, contains('Calories bar'));
    expect(csv, contains('█████░░░░░'));

    final graph = csv.substring(csv.indexOf('GRAPH DATA'));
    final row = graph
        .split('\n')
        .firstWhere((line) => line.startsWith('2026-01-05'));
    final cells = row.split(',');
    expect(cells[1], '1000'); // calorie count
    expect(cells[3], '1250'); // water count in ml
    expect(cells[5], '4'); // sleep count in hours (240 minutes)
  });

  test('both PDF exports render with their graphs', () async {
    final dietBytes = await DietExportService.buildPdf(_dietSummary());
    expect(dietBytes.isNotEmpty, isTrue);

    final workoutBytes = await ExportService.buildPdf(_workoutData());
    expect(workoutBytes.isNotEmpty, isTrue);
  });
}
