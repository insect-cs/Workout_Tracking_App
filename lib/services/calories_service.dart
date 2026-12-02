import 'dart:math';

import '../ai/ai_generator.dart';
import '../ai/ai_json.dart';
import '../models/calories_models.dart';
import '../services/gemini_service.dart' show GeminiException;

/// Calorie / BMI estimator with local mode support.
///
/// In [AiMode.api]: delegates to the existing Gemini API logic (unchanged).
/// In [AiMode.local]: all numbers (BMR, TDEE, daily/weekly targets) are
/// computed purely in Dart via [CalorieMath]; Gemma only writes the
/// human-readable tips/summary from those fixed numbers. If Gemma fails,
/// templated text from the KB is used instead. Numbers are never taken
/// from the model output.
class CaloriesService {
  CaloriesService();

  /// Generates a weekly calorie estimate.
  ///
  /// In local mode the [AiTextGenerator] is expected to be a
  /// [LocalGemmaGenerator] (or similar) that only receives the
  /// reference numbers and returns tips/summary.
  static Future<WeeklyCalorieEstimate> generateWeeklyEstimate(
    CalorieProfile profile, {
    AiTextGenerator? generator,
  }) async {
    // ---- STEP 1: Dart-only computation (always, both modes) ----
    final bmr = CalorieMath.bmr(
      age: profile.age,
      gender: profile.gender,
      heightCm: profile.heightCm,
      weightKg: profile.weightKg,
    );
    final tdee = CalorieMath.tdee(
      age: profile.age,
      gender: profile.gender,
      heightCm: profile.heightCm,
      weightKg: profile.weightKg,
      activity: profile.activity,
    );

    final int dailyTargetMaintenance = tdee.round();
    final int weeklyTargetMaintenance = dailyTargetMaintenance * 7;

    // Goal-adjusted targets. The primary goal is an explicit form field; the
    // activity level alone only describes how active the user is.
    final String primaryGoal = PrimaryGoal.normalize(profile.primaryGoal);
    final bool isFatLoss = primaryGoal == PrimaryGoal.fatLoss;
    final bool isWeightGain = primaryGoal == PrimaryGoal.weightGain;

    int dailyTarget = dailyTargetMaintenance;
    int weeklyTarget = weeklyTargetMaintenance;

    if (isFatLoss) {
      // -15%
      dailyTarget = (dailyTargetMaintenance * 85 ~/ 100);
      weeklyTarget = dailyTarget * 7;
    } else if (isWeightGain) {
      // +15%
      dailyTarget = (dailyTargetMaintenance * 115 ~/ 100);
      weeklyTarget = dailyTarget * 7;
    }

    // ---- STEP 2: Distribute 7 days with small variation ----
    final List<DayCalorieEstimate> days = [];
    final Random rng = Random();
    int remaining = dailyTarget * 7;
    for (int d = 0; d < 7; d++) {
      // Small +/- 5% variation per day, force total to match
      int dayCalories;
      if (d < 6) {
        dayCalories = (dailyTarget + rng.nextInt(11) - 5); // -5 to +5
        // Clamp to reasonable bounds
        dayCalories = dayCalories.clamp(
          dailyTarget * 90 ~/ 100,
          dailyTarget * 110 ~/ 100,
        );
        remaining -= dayCalories;
      } else {
        // Last day takes the remainder to match weekly total exactly
        dayCalories = remaining;
      }
      days.add(DayCalorieEstimate(
        day: _dayName(d + 1),
        calories: dayCalories,
        note: _dayNote(d + 1, profile.activity),
        generatedBy: GeneratedBy.api, // will be overwritten by caller if needed
      ));
    }

    // ---- STEP 3: Gemma / KB for tips/summary only ----
    String tipsText;
    String summaryText;

    final TextPrompt prompt = _buildTipsPrompt(
      profile,
      dailyTargetMaintenance,
      dailyTarget,
      tdee.round(),
      primaryGoal,
    );

    try {
      final AiResult genResult =
          await (generator ?? LocalGemmaGenerator()).generate(
        prompt.prompt,
        json: prompt.json,
      );
      final parsed = _decode(genResult.text);
      tipsText = (parsed['tips'] as List<dynamic>? ?? [])
          .map((t) => t.toString())
          .toList()
          .take(3)
          .join('; ');
      summaryText = (parsed['summary'] as String?) ?? '';
      if (summaryText.isEmpty) {
        // Fall back to KB-templated summary
        summaryText = _kbSummary(profile, dailyTargetMaintenance, dailyTarget);
      }
    } catch (_) {
      // Gemma failed - use KB-templated text
      tipsText = _kbTips(profile);
      summaryText = _kbSummary(profile, dailyTargetMaintenance, dailyTarget);
    }

    return WeeklyCalorieEstimate(
      id: 'c-${DateTime.now().millisecondsSinceEpoch}',
      profile: profile,
      bmr: bmr.round(),
      tdee: tdee.round(),
      dailyTarget: dailyTarget,
      weeklyTarget: weeklyTarget,
      summary: summaryText,
      days: days,
      tips: tipsText.isNotEmpty ? tipsText.split('; ') : _kbTips(profile).split('; '),
      createdAt: DateTime.now(),
      primaryGoal: primaryGoal,
      generatedBy: GeneratedBy.local,
    );
  }

  /// Generates a BMI estimate.
  static Future<BmiEstimate> generateBmiEstimate(
    CalorieProfile profile, {
    AiTextGenerator? generator,
  }) async {
    // ---- STEP 1: Dart-only computation (always) ----
    final bmi = CalorieMath.bmi(
      heightCm: profile.heightCm,
      weightKg: profile.weightKg,
    );
    final category = CalorieMath.bmiCategory(bmi);
    final range = CalorieMath.healthyWeightRange(profile.heightCm);

    // ---- STEP 2: Gemma / KB for interpretation only ----
    final TextPrompt prompt = _buildBmiPrompt(profile, bmi, category, range);

    String interpretation = '';
    List<String> recommendations = [];

    try {
      final AiResult genResult =
          await (generator ?? LocalGemmaGenerator()).generate(
        prompt.prompt,
        json: prompt.json,
      );
      final parsed = _decode(genResult.text);
      interpretation = (parsed['interpretation'] as String?) ?? '';
      recommendations = (parsed['recommendations'] as List<dynamic>? ?? [])
          .map((r) => r.toString())
          .toList();
      if (interpretation.isEmpty) {
        interpretation = _kbBmiInterpretation(bmi, category);
        recommendations = _kbBmiRecommendations(bmi, category);
      }
    } catch (_) {
      // Gemma failed - use KB-templated text
      interpretation = _kbBmiInterpretation(bmi, category);
      recommendations = _kbBmiRecommendations(bmi, category);
    }
    return BmiEstimate(
      id: 'b-${DateTime.now().millisecondsSinceEpoch}',
      profile: profile,
      bmi: bmi,
      category: category,
      healthyWeightRange: range,
      interpretation: interpretation,
      recommendations: recommendations,
      createdAt: DateTime.now(),
      generatedBy: GeneratedBy.local,
    );
  }

  // ==================================================================
  // Prompt building for Gemma (tips/summary only)
  // ==================================================================

  static TextPrompt _buildTipsPrompt(
    CalorieProfile profile,
    int dailyTargetMaintenance,
    int dailyTarget,
    int tdee,
    String primaryGoal,
  ) {
    return TextPrompt(
      prompt: '''
You are an expert registered dietitian. Based on the following Dart-computed reference values, write 3 short, practical tips and a 2-sentence summary for the user.

REFERENCE VALUES (Dart-computed, do not change):
- BMR: ${CalorieMath.bmr(age: profile.age, gender: profile.gender, heightCm: profile.heightCm, weightKg: profile.weightKg).round()} kcal/day
- TDEE (maintenance): ${tdee.round()} kcal/day
- Primary goal: $primaryGoal
- Daily target (adjusted for the primary goal): $dailyTarget kcal/day

TASK:
Return STRICTLY VALID JSON with exactly these keys:
{
  "tips": ["tip 1", "tip 2", "tip 3"],
  "summary": "2-sentence summary of the daily target and how it relates to the maintenance TDEE."
}
No markdown, no code fences, no extra text.
''',
      json: true,
    );
  }

  static TextPrompt _buildBmiPrompt(
    CalorieProfile profile,
    double bmi,
    String category,
    String range,
  ) {
    return TextPrompt(
      prompt: '''
You are an expert registered dietitian. Based on the following Dart-computed BMI value, write a 2-3 sentence interpretation and 3 short, practical recommendations for the user.

REFERENCE VALUES (Dart-computed, do not change):
- BMI: ${bmi.toStringAsFixed(1)}
- WHO category: $category
- Healthy weight range for this height: $range

TASK:
Return STRICTLY VALID JSON with exactly these keys:
{
  "interpretation": "2-3 sentence explanation of what this BMI means for this user",
  "recommendations": ["recommendation 1", "recommendation 2", "recommendation 3"]
}
No markdown, no code fences, no extra text.
''',
      json: true,
    );
  }

  // ==================================================================
  // KB-templated fallback text
  // ==================================================================

  static String _kbTips(CalorieProfile profile) {
    final activity = profile.activity;
    if (activity.toLowerCase().contains('sedentary') ||
        activity.toLowerCase().contains('little')) {
      return ' aim for 30 minutes of brisk walking most days; drink water before meals; '
          'include a protein source at each meal.';
    }
    if (activity.toLowerCase().contains('moderate')) {
      return ' add 2 strength-training sessions per week; balance carbs and protein after workouts; '
          'choose whole-grain carbs over refined ones.';
    }
    // active / very active
    return ' prioritize post-workout protein (20-30g within 30 min); carbs for refuelling within 2 hours; '
        'replenish electrolytes on heavy training days.';
  }

  static String _kbSummary(
    CalorieProfile profile,
    int dailyTargetMaintenance,
    int dailyTarget,
  ) {
    final goal = PrimaryGoal.normalize(profile.primaryGoal);
    final goalText = goal == PrimaryGoal.fatLoss
        ? 'a fat-loss deficit'
        : goal == PrimaryGoal.weightGain
        ? 'a weight-gain surplus'
        : 'maintenance';
    return 'Maintenance is $dailyTargetMaintenance kcal/day from Mifflin-St Jeor BMR and your activity level; '
        'your daily target is $dailyTarget kcal/day for $goalText. '
        'Adjust ±10 % depending on progress over 2-3 weeks.';
  }

  static String _kbBmiInterpretation(double bmi, String category) {
    return 'Your BMI of ${bmi.toStringAsFixed(1)} falls in the $category range. '
        'BMI does not account for muscle mass or body composition; '
        'consider waist circumference and how you feel.';
  }

  static List<String> _kbBmiRecommendations(double bmi, String category) {
    final List<String> recs = [];
    if (category == 'Underweight') {
      recs.add(' Aim for a modest calorie surplus with nutrient-dense foods.');
      recs.add(' Include strength training to build muscle mass.');
    } else if (category == 'Overweight') {
      recs.add(' A modest calorie deficit (≈500 kcal/day) can promote gradual loss.');
      recs.add(' Combine cardio (150 min/week) with resistance training 2-3 times/week.');
    } else {
      recs.add(' Focus on balanced meals: vegetables, protein, whole grains, healthy fats.');
      recs.add(' Regular physical activity (150 min moderate-intensity per week) supports overall health.');
    }
    // Ensure we always have 3 recommendations
    while (recs.length < 3) {
      recs.add('Maintain regular meal patterns and stay hydrated.');
    }
    return recs;
  }

  // ==================================================================
  // JSON decoding helper
  // ==================================================================

  static Map<String, dynamic> _decode(String raw) {
    final parsed = AiJson.tryDecodeObject(raw);
    if (parsed == null) {
      throw const GeminiException(
        'Could not parse the estimate from the AI. Please try again.',
      );
    }
    return parsed;
  }

  // ==================================================================
  // Day name helper
  // ==================================================================

  static String _dayName(int d) {
    switch (d) {
      case 1:
        return 'Monday';
      case 2:
        return 'Tuesday';
      case 3:
        return 'Wednesday';
      case 4:
        return 'Thursday';
      case 5:
        return 'Friday';
      case 6:
        return 'Saturday';
      case 7:
        return 'Sunday';
      default:
        return 'Day $d';
    }
  }

  // ==================================================================
  // Day note helper
  // ==================================================================

  static String _dayNote(int dayNum, String activity) {
    // Very simple per-day note based on day number
    if (dayNum == 1) return 'Start the week strong with a protein-rich breakfast.';
    if (dayNum == 7) return 'Wrap the week with a light, veg-focused dinner.';
    return 'Stay consistent with your daily calorie target.';
  }
}

// ==================================================================
// Helper class for building Gemma prompts
// ==================================================================

class TextPrompt {
  final String prompt;
  final bool json;

  TextPrompt({required this.prompt, required this.json});
}
