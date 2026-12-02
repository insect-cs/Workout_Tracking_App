import '../ai/ai_generator.dart';
import '../ai/ai_json.dart';
import '../models/workout_models.dart';
import 'youtube_service.dart';

/// Error thrown when a Gemini-backed generation call fails.
class GeminiException implements Exception {
  const GeminiException(this.message);

  final String message;

  @override
  String toString() => 'GeminiException: $message';
}

class GeminiService {
  /// Calls the Gemini API and returns a [WorkoutModel] with AI-generated exercises.
  ///
  /// If [generator] is provided, it wraps the same prompt/parsing logic but
  /// uses the given [AiTextGenerator] (e.g. from [AiModeController]) instead of
  /// the direct key/endpoint call. When [generator] is null the default
  /// [GeminiApiGenerator] is used.
  static Future<WorkoutModel> generateWorkout({
    required String name,
    required List<String> muscles,
    required String duration,
    required String difficulty,
    required String equipment,
    AiTextGenerator? generator,
  }) async {
    final focusStr = muscles.isEmpty ? 'Full Body' : muscles.join(' & ');

    final prompt =
        '''
You are an expert certified personal trainer and sports scientist.
Generate a detailed, safe, and science-backed workout plan based on the user's inputs below.

WORKOUT PARAMETERS:
- Routine Name: $name
- Target Muscles: ${muscles.isEmpty ? 'Full Body' : muscles.join(' & ')}
- Duration: $duration
- Difficulty Level: $difficulty
- Equipment Available: $equipment

INSTRUCTIONS:
Return ONLY a valid JSON object (no markdown, no code fences, no explanation) with this exact structure:
{
  "exercises": [
    {
      "name": "Exercise Name",
      "category": "Muscle Group",
      "difficulty": "$difficulty",
      "target": "Primary muscles targeted • Equipment used",
      "equipment": "Equipment name",
      "sets": "X sets",
      "reps": "X-X reps",
      "rest": "Xs",
      "pr": "Suggested starting weight or Bodyweight",
      "videoUrl": "https://www.youtube.com/results?search_query=...",
      "cues": [
        "Detailed coaching cue 1 for proper form.",
        "Detailed coaching cue 2 for safety.",
        "Detailed coaching cue 3 for performance."
      ]
    }
  ]
}

RULES:
- Include 4 to 6 exercises appropriate for the target muscles and difficulty.
- Each exercise must have exactly 3 coaching cues that are detailed and actionable.
- Match exercise selection to the available equipment: $equipment.
- Respect the difficulty level ($difficulty): Beginner uses lighter loads and simpler movements; Advanced uses compound lifts and higher RPE.
- Ensure exercises fit within the $duration timeframe.
- The JSON must be strictly valid — no trailing commas, no comments.
''';

    final AiResult result;
    if (generator != null) {
      result = await generator.generate(prompt, json: true);
    } else {
      result = await GeminiApiGenerator().generate(prompt, json: true);
    }

    final parsed = AiJson.tryDecodeObject(result.text);
    if (parsed == null) {
      throw const GeminiException(
        'Could not parse the workout plan from the AI. Please try again.',
      );
    }

    final exercisesJson = parsed['exercises'] as List<dynamic>?;
    if (exercisesJson == null || exercisesJson.isEmpty) {
      throw const GeminiException(
        'Gemini returned an empty exercise list. Please try again.',
      );
    }

    final exercises = await Future.wait(
      exercisesJson.map((e) async {
        final ex = e as Map<String, dynamic>;
        final cuesRaw = ex['cues'] as List<dynamic>? ?? [];
        final exerciseName = (ex['name'] as String?) ?? 'Unknown Exercise';

        // Obtain exact matching video demonstration for this exercise
        String? resolvedVideo = ex['videoUrl'] as String?;
        if (resolvedVideo == null ||
            resolvedVideo.isEmpty ||
            resolvedVideo.contains('search_query')) {
          resolvedVideo = await YouTubeService.getExactVideoUrl(exerciseName);
        }

        return ExerciseModel(
          name: exerciseName,
          category: (ex['category'] as String?) ?? focusStr,
          difficulty: (ex['difficulty'] as String?) ?? difficulty,
          target: (ex['target'] as String?) ?? focusStr,
          equipment: (ex['equipment'] as String?) ?? equipment,
          sets: (ex['sets'] as String?) ?? '3 sets',
          reps: (ex['reps'] as String?) ?? '10 reps',
          rest: (ex['rest'] as String?) ?? '60s',
          pr: (ex['pr'] as String?) ?? 'Start light',
          videoUrl: resolvedVideo,
          cues: cuesRaw.map((c) => c.toString()).toList(),
        );
      }),
    );

    return WorkoutModel(
      id: 'w-${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim().isEmpty ? 'AI $focusStr Blast' : name.trim(),
      focus: focusStr,
      duration: duration,
      difficulty: difficulty,
      date: 'AI Generated',
      exercises: exercises,
      aiMode: AiResult.modeToString(result.mode),
      aiModelName: result.modelName,
    );
  }


}
