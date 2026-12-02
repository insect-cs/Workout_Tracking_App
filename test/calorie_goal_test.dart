import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/ai/ai_generator.dart';
import 'package:workout_app/ai/ai_mode.dart';
import 'package:workout_app/models/calories_models.dart';
import 'package:workout_app/screens/calories_screen.dart';
import 'package:workout_app/services/calories_service.dart';

class _FakeGenerator extends AiTextGenerator {
  @override
  Future<AiResult> generate(
    String prompt, {
    String? system,
    bool json = false,
    double? temperature,
    Duration? timeout,
  }) async {
    return const AiResult(
      text: '{"tips":["tip 1","tip 2","tip 3"],"summary":"A short summary."}',
      mode: AiMode.api,
      modelName: 'test-model',
      durationMs: 0,
    );
  }

  @override
  String get modeLabel => 'API';

  @override
  AiMode get mode => AiMode.api;
}

const _baseProfile = CalorieProfile(
  age: 30,
  gender: 'Male',
  heightCm: 175,
  weightKg: 70,
  activity: 'Little or no exercise',
);

void main() {
  test('primary goal choices are fat loss and weight gain', () {
    expect(PrimaryGoal.choices, ['Fat loss', 'Weight gain']);
    expect(PrimaryGoal.normalize('fat_loss'), PrimaryGoal.fatLoss);
    expect(PrimaryGoal.normalize('Weight gain'), PrimaryGoal.weightGain);
    expect(PrimaryGoal.normalize(null), PrimaryGoal.maintenance);
  });

  test('fat loss target is a 15 percent deficit and weight gain a surplus',
      () async {
    final maintenance = CalorieMath.tdee(
      age: _baseProfile.age,
      gender: _baseProfile.gender,
      heightCm: _baseProfile.heightCm,
      weightKg: _baseProfile.weightKg,
      activity: _baseProfile.activity,
    ).round();

    final loss = await CaloriesService.generateWeeklyEstimate(
      const CalorieProfile(
        age: 30,
        gender: 'Male',
        heightCm: 175,
        weightKg: 70,
        activity: 'Little or no exercise',
        primaryGoal: PrimaryGoal.fatLoss,
      ),
      generator: _FakeGenerator(),
    );
    expect(loss.dailyTarget, (maintenance * 85 ~/ 100));
    expect(loss.weeklyTarget, loss.dailyTarget * 7);
    expect(loss.primaryGoal, PrimaryGoal.fatLoss);
    expect(loss.days.fold<int>(0, (sum, day) => sum + day.calories),
        loss.weeklyTarget);

    final gain = await CaloriesService.generateWeeklyEstimate(
      const CalorieProfile(
        age: 30,
        gender: 'Male',
        heightCm: 175,
        weightKg: 70,
        activity: 'Little or no exercise',
        primaryGoal: PrimaryGoal.weightGain,
      ),
      generator: _FakeGenerator(),
    );
    expect(gain.dailyTarget, (maintenance * 115 ~/ 100));
    expect(gain.weeklyTarget, gain.dailyTarget * 7);
    expect(gain.primaryGoal, PrimaryGoal.weightGain);
    expect(gain.dailyTarget, greaterThan(loss.dailyTarget));
  });

  test('primary goal survives weekly estimate JSON round trips', () {
    final weekly = WeeklyCalorieEstimate(
      id: 'weekly-goal',
      profile: const CalorieProfile(
        age: 30,
        gender: 'Male',
        heightCm: 175,
        weightKg: 70,
        activity: 'Little or no exercise',
        primaryGoal: PrimaryGoal.weightGain,
      ),
      bmr: 1650,
      tdee: 1980,
      dailyTarget: 2277,
      weeklyTarget: 15939,
      summary: 'Summary',
      days: const [DayCalorieEstimate(day: 'Monday', calories: 2277)],
      tips: const ['Tip'],
      createdAt: DateTime(2026, 12, 2),
      primaryGoal: PrimaryGoal.weightGain,
    );

    final restored = WeeklyCalorieEstimate.fromJson(weekly.toJson());
    expect(restored.primaryGoal, PrimaryGoal.weightGain);
    expect(restored.profile.primaryGoal, PrimaryGoal.weightGain);
  });

  testWidgets('weekly estimate form offers a primary goal field', (tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: CaloriesScreen()));
    await tester.pumpAndSettle();

    expect(find.text('PRIMARY GOAL'), findsOneWidget);
    expect(find.text('Fat loss'), findsOneWidget);
    expect(find.text('Weight gain'), findsOneWidget);

    await tester.tap(find.text('Weight gain'));
    await tester.pumpAndSettle();
    expect(find.text('Weight gain'), findsOneWidget);
  });
}
