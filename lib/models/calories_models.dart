/// Local reference math used both to seed the Gemini prompt and to sanity
/// check the values shown in the UI. Kept separate from parsing so it is
/// independently testable.
class CalorieMath {
  static const List<String> activityLevels = [
    'Little or no exercise',
    '1-3 days/week (Light)',
    '4-5 days/week (moderate)',
    'intense exercise 3-4 days/week (active)',
    'intense exercise 6-7 days/week (very active)',
    'very intense exercise daily (Extra active)',
  ];

  static const List<double> activityMultipliers = [
    1.2,
    1.375,
    1.55,
    1.725,
    1.9,
    2.0,
  ];

  /// Mifflin-St Jeor basal metabolic rate (kcal/day).
  static double bmr({
    required int age,
    required String gender,
    required double heightCm,
    required double weightKg,
  }) {
    const genderOffset = {'male': 5.0, 'female': -161.0, 'other': -78.0};
    return 10 * weightKg +
        6.25 * heightCm -
        5 * age +
        (genderOffset[gender.toLowerCase()] ?? -78.0);
  }

  static double activityMultiplier(String activity) {
    final index = activityLevels.indexOf(activity);
    return index < 0 ? 1.2 : activityMultipliers[index];
  }

  static double tdee({
    required int age,
    required String gender,
    required double heightCm,
    required double weightKg,
    required String activity,
  }) {
    return bmr(
          age: age,
          gender: gender,
          heightCm: heightCm,
          weightKg: weightKg,
        ) *
        activityMultiplier(activity);
  }

  static double bmi({required double heightCm, required double weightKg}) {
    if (heightCm <= 0) return 0;
    final meters = heightCm / 100;
    return weightKg / (meters * meters);
  }

  /// Macro split percentages of the daily calorie target.
  static const double proteinPercent = 0.3;
  static const double carbsPercent = 0.4;
  static const double fatPercent = 0.3;

  /// Protein grams derived from a total calorie target (kcal / 4).
  static int proteinG({required double tdee}) =>
      (tdee * proteinPercent / 4).round();

  /// Carbohydrate grams derived from a total calorie target (kcal / 4).
  static int carbsG({required double tdee}) => (tdee * carbsPercent / 4).round();

  /// Fat grams derived from a total calorie target (kcal / 9).
  static int fatG({required double tdee}) => (tdee * fatPercent / 9).round();

  static String bmiCategory(double bmi) {
    if (bmi < 18.5) return 'Underweight';
    if (bmi < 25) return 'Normal weight';
    if (bmi < 30) return 'Overweight';
    return 'Obese';
  }

  /// WHO healthy weight range (BMI 18.5 - 24.9) for a given height.
  static String healthyWeightRange(double heightCm) {
    if (heightCm <= 0) return '-';
    final meters = heightCm / 100;
    final low = 18.5 * meters * meters;
    final high = 24.9 * meters * meters;
    return '${low.round()} - ${high.round()} kg';
  }
}

/// Primary goal offered on the weekly estimate form.
///
/// Only "Fat loss" and "Weight gain" are selectable in the UI. [maintenance]
/// is kept as the neutral default for older saved forms and BMI results so
/// existing estimates do not silently change their targets.
class PrimaryGoal {
  const PrimaryGoal._();

  static const String fatLoss = 'Fat loss';
  static const String weightGain = 'Weight gain';
  static const String maintenance = 'Maintenance';

  static const List<String> choices = [fatLoss, weightGain];

  /// Accepts either a display label or a stored enum-style name.
  static String normalize(String? value) {
    final raw = (value ?? '').trim();
    if (raw.isEmpty) return maintenance;
    final lower = raw.toLowerCase();
    if (lower == 'fatloss' || lower == 'fat_loss' || lower.contains('loss')) {
      return fatLoss;
    }
    if (lower == 'weightgain' ||
        lower == 'weight_gain' ||
        lower.contains('gain')) {
      return weightGain;
    }
    return maintenance;
  }
}

/// Mode used to generate a calorie/BMI result, persisted in JSON as ``'api'`` or ``'local'``.
enum GeneratedBy { api, local;

  static GeneratedBy fromJsonString(String value) =>
      value == 'api' ? GeneratedBy.api : GeneratedBy.local;
}

extension GeneratedByString on GeneratedBy {
  String toJsonString() => name;
}

/// Calorie profile collected on the Calories form.
class CalorieProfile {
  final int age;
  final String gender;
  final double heightCm;
  final double weightKg;
  final String activity;

  /// Goal selected on the weekly estimate form (fat loss / weight gain).
  final String primaryGoal;

  const CalorieProfile({
    required this.age,
    required this.gender,
    required this.heightCm,
    required this.weightKg,
    required this.activity,
    this.primaryGoal = PrimaryGoal.maintenance,
  });

  Map<String, dynamic> toJson() => {
    'age': age,
    'gender': gender,
    'heightCm': heightCm,
    'weightKg': weightKg,
    'activity': activity,
    'primaryGoal': primaryGoal,
  };

  factory CalorieProfile.fromJson(Map<String, dynamic> json) => CalorieProfile(
    age: (json['age'] as num?)?.toInt() ?? 30,
    gender: (json['gender'] as String?) ?? 'Male',
    heightCm: (json['heightCm'] as num?)?.toDouble() ?? 175,
    weightKg: (json['weightKg'] as num?)?.toDouble() ?? 70,
    activity: (json['activity'] as String?) ?? CalorieMath.activityLevels.first,
    primaryGoal: PrimaryGoal.normalize(json['primaryGoal'] as String?),
  );
}

/// One generated calorie/day estimate returned by Gemini / local model.
class DayCalorieEstimate {
  final String day;
  final int calories;
  final String note;
  final GeneratedBy generatedBy;

  const DayCalorieEstimate({
    required this.day,
    required this.calories,
    this.note = '',
    this.generatedBy = GeneratedBy.api,
  });

  Map<String, dynamic> toJson() => {
    'day': day,
    'calories': calories,
    'note': note,
    'generatedBy': generatedBy.toJsonString(),
  };

  factory DayCalorieEstimate.fromJson(Map<String, dynamic> json) => DayCalorieEstimate(
    day: (json['day'] as String?) ?? '',
    calories: (json['calories'] as num?)?.toInt() ?? 0,
    note: (json['note'] as String?) ?? '',
    generatedBy: json['generatedBy'] != null
        ? GeneratedBy.fromJsonString(json['generatedBy'] as String)
        : GeneratedBy.api,
  );
}

/// One generated calorie / BMI result saved from a result view.
///
/// The wrapper keeps a separate history id and saved timestamp so the same
/// generated response can be recognised without colliding with new generations.
class WeeklyCalorieEstimate {
  final String id;
  final CalorieProfile profile;
  final int bmr;
  final int tdee;
  final int dailyTarget;
  final int weeklyTarget;
  final String summary;
  final List<DayCalorieEstimate> days;
  final List<String> tips;
  final DateTime createdAt;
  final GeneratedBy generatedBy;

  /// Primary goal this estimate was generated for.
  final String primaryGoal;

  const WeeklyCalorieEstimate({
    required this.id,
    required this.profile,
    required this.bmr,
    required this.tdee,
    required this.dailyTarget,
    required this.weeklyTarget,
    required this.summary,
    required this.days,
    required this.tips,
    required this.createdAt,
    this.primaryGoal = PrimaryGoal.maintenance,
    this.generatedBy = GeneratedBy.api,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'profile': profile.toJson(),
    'primaryGoal': primaryGoal,
    'bmr': bmr,
    'tdee': tdee,
    'dailyTarget': dailyTarget,
    'weeklyTarget': weeklyTarget,
    'summary': summary,
    'days': days.map((day) => day.toJson()).toList(),
    'tips': tips,
    'createdAt': createdAt.toIso8601String(),
    'generatedBy': generatedBy.toJsonString(),
  };

  factory WeeklyCalorieEstimate.fromJson(Map<String, dynamic> json) {
    final profile = CalorieProfile.fromJson(
      (json['profile'] as Map<String, dynamic>?) ?? const {},
    );
    return WeeklyCalorieEstimate(
      id: (json['id'] as String?) ?? '',
      profile: profile,
      bmr: (json['bmr'] as num?)?.toInt() ?? 0,
      tdee: (json['tdee'] as num?)?.toInt() ?? 0,
      dailyTarget: (json['dailyTarget'] as num?)?.toInt() ?? 0,
      weeklyTarget: (json['weeklyTarget'] as num?)?.toInt() ?? 0,
      summary: (json['summary'] as String?) ?? '',
      days:
          (json['days'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(DayCalorieEstimate.fromJson)
              .toList() ??
          const <DayCalorieEstimate>[],
      tips:
          (json['tips'] as List<dynamic>?)
              ?.map((value) => value.toString())
              .toList() ??
          const <String>[],
      primaryGoal: PrimaryGoal.normalize(
        (json['primaryGoal'] as String?) ?? profile.primaryGoal,
      ),
      createdAt:
          DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
          DateTime.now(),
      generatedBy: json['generatedBy'] != null
          ? GeneratedBy.fromJsonString(json['generatedBy'] as String)
          : GeneratedBy.api,
    );
  }
}

/// One generated BMI result saved from a result view.
class BmiEstimate {
  final String id;
  final CalorieProfile profile;
  final double bmi;
  final String category;
  final String healthyWeightRange;
  final String interpretation;
  final List<String> recommendations;
  final DateTime createdAt;
  final GeneratedBy generatedBy;

  const BmiEstimate({
    required this.id,
    required this.profile,
    required this.bmi,
    required this.category,
    required this.healthyWeightRange,
    required this.interpretation,
    required this.recommendations,
    required this.createdAt,
    this.generatedBy = GeneratedBy.api,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'profile': profile.toJson(),
    'bmi': bmi,
    'category': category,
    'healthyWeightRange': healthyWeightRange,
    'interpretation': interpretation,
    'recommendations': recommendations,
    'createdAt': createdAt.toIso8601String(),
    'generatedBy': generatedBy.toJsonString(),
  };

  factory BmiEstimate.fromJson(Map<String, dynamic> json) => BmiEstimate(
    id: (json['id'] as String?) ?? '',
    profile: CalorieProfile.fromJson(
      (json['profile'] as Map<String, dynamic>?) ?? const {},
    ),
    bmi: (json['bmi'] as num?)?.toDouble() ?? 0,
    category: (json['category'] as String?) ?? '',
    healthyWeightRange: (json['healthyWeightRange'] as String?) ?? '',
    interpretation: (json['interpretation'] as String?) ?? '',
    recommendations:
        (json['recommendations'] as List<dynamic>?)
            ?.map((value) => value.toString())
            .toList() ??
        const <String>[],
    createdAt:
        DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
        DateTime.now(),
    generatedBy:
        json['generatedBy'] != null
            ? GeneratedBy.fromJsonString(json['generatedBy'] as String)
            : GeneratedBy.api,
  );
}

/// One saved calorie/BMI response from a result view.
class SavedCalorieEntry {
  final String id;
  final WeeklyCalorieEstimate? weekly;
  final BmiEstimate? bmi;
  final DateTime savedAt;

  const SavedCalorieEntry({
    required this.id,
    this.weekly,
    this.bmi,
    required this.savedAt,
  });

  /// Whether this saved response holds a weekly estimate (vs a single BMI result).
  bool get isWeekly => weekly != null;

  /// Short human-readable title for the saved response.
  String get title =>
      weekly != null ? 'Weekly calorie estimate' : 'BMI result';

  Map<String, dynamic> toJson() => {
        'id': id,
        'weekly': weekly?.toJson(),
        'bmi': bmi?.toJson(),
        'savedAt': savedAt.toIso8601String(),
      };

  factory SavedCalorieEntry.fromJson(Map<String, dynamic> json) => SavedCalorieEntry(
        id: (json['id'] as String?) ?? '',
        weekly: json['weekly'] != null
            ? WeeklyCalorieEstimate.fromJson(
                json['weekly'] as Map<String, dynamic>,
              )
            : null,
        bmi: json['bmi'] != null
            ? BmiEstimate.fromJson(json['bmi'] as Map<String, dynamic>)
            : null,
        savedAt:
            DateTime.tryParse((json['savedAt'] as String?) ?? '') ??
                DateTime.now(),
      );
}