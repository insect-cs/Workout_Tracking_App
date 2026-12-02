import '../ai/ai_generator.dart';
import '../ai/ai_json.dart';
import '../ai/ai_mode.dart';
import '../models/plan_models.dart';
import '../models/workout_models.dart';
import '../services/local_plan_generator.dart';
import 'gemini_service.dart' show GeminiException;
import 'youtube_service.dart';

/// Service for generating training plans via API or local Gemma mode.
class PlanService {
  /// Generates a plan for [scope] from the collected [details].
  /// If [generator] is provided, it is used; otherwise the default API generator
  /// is used. When in [AiMode.local], [LocalPlanGenerator] is used instead.
  static Future<GeneratedPlan> generatePlan({
    required PlanDetails details,
    required PlanScope scope,
    AiTextGenerator? generator,
  }) async {
    // Determine the mode and select the appropriate generator.
    final mode = generator?.mode ?? AiModeController.instance.mode;

    if (mode == AiMode.local) {
      // Use the local plan generator which builds a deterministic skeleton
      // and optionally passes candidates to Gemma for augmentation.
      final localGen = LocalPlanGenerator();
      return await localGen.generatePlan(
        details: details,
        scope: scope,
      );
    }

    // Default: use the Gemini API generator (original behaviour).
    final gen = generator ?? GeminiApiGenerator();

    final isWeekly = scope == PlanScope.week;
    final dayLabel = details.dayLabel ?? 'Day 1';
    final exerciseTypes = details.exerciseTypes.isEmpty
        ? 'No specific preference - choose the most suitable split'
        : details.exerciseTypes.join(' & ');
    final combination =
        details.exerciseCombination.trim().isEmpty
            ? 'None specified - choose freely'
            : details.exerciseCombination;
    // Neutral label used only if Gemini omits a category/target/focus field.
    final labelFallback =
        details.exerciseTypes.isEmpty ? 'General' : details.exerciseTypes.join(' & ');

    final prompt =
      '''
You are an expert certified strength and conditioning coach.
Generate a detailed, safe and realistic training plan from the user's inputs.

TRAINEE PROFILE:
- Primary Goal: ${details.goal}
- Experience Level: ${details.experienceLevel}
- Equipment Available: ${details.equipment}
- Days Per Week Committed: ${details.daysPerWeek}
- Selected Day (single-day plan): $dayLabel
- Exercise Types to Include: $exerciseTypes
- Exercise Combination: $combination
- Plan Scope: ${isWeekly ? 'FULL WEEK' : 'SINGLE DAY'}

INSTRUCTIONS:
Return ONLY a valid JSON object (no markdown, no code fences, no explanation) with this exact structure:
{
  "title": "Short motivating plan title",
  "overview": "2-3 sentence overview explaining how the plan serves the goal",
  "days": [
    {
      "label": "Day 1 - Monday",
      "workoutName": "Full Body Strength A",
      "focus": "Full Body",
      "note": "Short coaching note for this day",
      "exercises": [
        {
          "name": "Exercise Name",
          "category": "Muscle Group",
          "sets": "3 sets",
          "reps": "8-10 reps",
          "rest": "90s",
          "cues": ["Form cue 1", "Safety cue 2", "Performance cue 3"]
        }
      ]
    }
  ]
}

RULES:
- Scope is ${isWeekly ? 'a full week' : 'a single day'}. For a full week, return exactly ${details.daysPerWeek} entries for training days plus any rest / light-cardio days needed to cover all 7 days, and use day labels such as "Day 1 - Monday".
- Build each day primarily from the selected exercise types: $exerciseTypes. Include the "Rest/Light Cardio" option where recovery makes sense.
- Pair the muscle groups in the Exercise Combination ($combination) in the same sessions. For a single day, train all of those groups in that one workout. For a full week, spread the combination across the training days while keeping the listed groups together where sensible. If no combination was specified, choose an effective split yourself.
- Only prescribe movements possible with: ${details.equipment}.
- Respect the experience level (${details.experienceLevel}): beginners get simple technique-focused movements, intermediates get moderate loading, advanced get compound/higher-intensity variations.
- Align volume, rep ranges, rest periods and exercise selection with the goal: ${details.goal}.
- Give every exercise 2 or 3 short, actionable coaching cues.
- The JSON must be strictly valid - no trailing commas, no comments.
''';

    final AiResult result = await gen.generate(prompt, json: true);

    // The AI generator returns the raw JSON text when [json] is true.
    final parsed = AiJson.tryDecodeObject(result.text);
    if (parsed == null) {
      throw GeminiException(
        'Could not parse the plan from the AI. Please try again.',
      );
    }

    final daysJson = parsed['days'] as List<dynamic>?;
    if (daysJson == null || daysJson.isEmpty) {
      throw GeminiException(
        'Gemini returned an empty plan. Please try again.',
      );
    }

    final days = <PlanDay>[];
    for (final entry in daysJson) {
      final dayMap = entry as Map<String, dynamic>;
      final exercisesJson = dayMap['exercises'] as List<dynamic>? ?? [];
      final exercises = exercisesJson.map((e) {
        final ex = e as Map<String, dynamic>;
        final name = (ex['name'] as String?)?.trim() ?? '';
        final cues = (ex['cues'] as List<dynamic>? ?? [])
            .map((cue) => cue.toString())
            .toList();
        final videoUrl = ex['videoUrl'] as String?;
        return ExerciseModel(
          name: name.isEmpty ? 'Exercise' : name,
          category: (ex['category'] as String?)?.trim().isNotEmpty == true
              ? ex['category'] as String
              : labelFallback,
          difficulty: details.experienceLevel,
          target: (ex['target'] as String?) ?? labelFallback,
          equipment: details.equipment,
          sets: (ex['sets'] as String?) ?? '3 sets',
          reps: (ex['reps'] as String?) ?? '10 reps',
          rest: (ex['rest'] as String?) ?? '60s',
          pr: (ex['pr'] as String?) ?? 'Bodyweight',
          cues: cues,
          videoUrl: (videoUrl == null || videoUrl.isEmpty) ? null : videoUrl,
        );
      }).toList();

      days.add(PlanDay(
        label: (dayMap['label'] as String?)?.trim().isNotEmpty == true
            ? dayMap['label'] as String
            : (isWeekly ? 'Training Day' : dayLabel),
        workoutName: (dayMap['workoutName'] as String?)?.trim().isNotEmpty == true
            ? dayMap['workoutName'] as String
            : 'Workout',
        focus: (dayMap['focus'] as String?)?.trim().isNotEmpty == true
            ? dayMap['focus'] as String
            : labelFallback,
        note: (dayMap['note'] as String?) ?? '',
        exercises: exercises,
      ));
    }

    // Attach YouTube demonstrations (unchanged logic).
    final pendingNames = <String, String>{};
    for (final day in days) {
      for (final exercise in day.exercises) {
        final url = exercise.videoUrl;
        if (url == null || url.isEmpty || url.contains('search_query')) {
          pendingNames.putIfAbsent(
            exercise.name.toLowerCase(),
            () => exercise.name,
          );
        }
      }
    }

    if (pendingNames.isNotEmpty) {
      final uniqueNames = pendingNames.values.toList();
      final resolvedUrls = await Future.wait(
        uniqueNames.map((name) => YouTubeService.getExactVideoUrl(name)),
      );
      final resolvedByKey = <String, String>{};
      for (var i = 0; i < uniqueNames.length; i++) {
        resolvedByKey[uniqueNames[i].toLowerCase()] = resolvedUrls[i];
      }

      for (var dayIndex = 0; dayIndex < days.length; dayIndex++) {
        final day = days[dayIndex];
        final withVideos = day.exercises.map((exercise) {
          final resolved = resolvedByKey[exercise.name.toLowerCase()];
          if (resolved == null || resolved.isEmpty) return exercise;
          return exercise.copyWith(videoUrl: resolved);
        }).toList();
        days[dayIndex] = day.copyWith(exercises: withVideos);
      }
    }

    return GeneratedPlan(
      id: 'p-${DateTime.now().millisecondsSinceEpoch}',
      scope: scope,
      title: (parsed['title'] as String?)?.trim().isNotEmpty == true
          ? parsed['title'] as String
          : (isWeekly ? 'Your Weekly Plan' : 'Your Single-Day Plan'),
      overview: (parsed['overview'] as String?) ?? '',
      details: details,
      days: days,
      createdAt: DateTime.now(),
    );
  }
}
