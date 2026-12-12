import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:workout_app/agent/agent_prompt.dart';
import 'package:workout_app/services/kb_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    Hive.init(Directory.current.path);
  });

  test(
    'KB contains app navigation guides and retrieves the matching screen',
    () async {
      await KnowledgeBase.instance.ensureInitialized();

      final guides = KnowledgeBase.instance.allEntries.where(
        (entry) => entry.data['category'] == 'app_guide',
      );
      expect(guides.length, greaterThanOrEqualTo(8));

      final results = await KnowledgeBase.instance.retrieve(
        'where is the diet planner and how do I log food?',
        k: 3,
      );
      expect(
        results.map((result) => result.entry.id),
        contains('Diet Planner flow'),
      );

      final loggerResults = await KnowledgeBase.instance.retrieve(
        'how do I use the logger progress graph tab?',
        k: 3,
      );
      expect(
        loggerResults.map((result) => result.entry.id),
        contains('Logger section tracker history and progress graph'),
      );
    },
  );

  test('agent prompt exposes the app map in both API and local modes', () {
    final now = DateTime(2026, 1, 2);

    final apiPrompt = AgentPrompt.buildSystemPrompt(
      now: now,
      tools: const [],
      compact: false,
    );
    expect(apiPrompt, contains('APP MAP'));
    expect(apiPrompt, contains('Saved Workouts'));
    expect(apiPrompt, contains('app-navigation questions'));

    final localPrompt = AgentPrompt.buildSystemPrompt(
      now: now,
      tools: const [],
      compact: true,
    );
    expect(localPrompt, contains('App: Home/Plan/Calories'));
    expect(localPrompt, contains('app-navigation questions'));
  });

  test('workout and food user-input fields are exposed in both modes', () {
    final now = DateTime(2026, 1, 2);
    for (final compact in [false, true]) {
      final prompt = AgentPrompt.buildSystemPrompt(
        now: now,
        tools: const [],
        compact: compact,
      );
      expect(prompt, contains('target_muscle'));
      expect(prompt, contains('exercises_performed'));
      expect(prompt, contains('workout_duration_minutes'));
      expect(prompt, contains('isUserInput'));
      expect(prompt, contains('marked_as'));
      expect(prompt, contains('Mark this Entry as'));
      expect(prompt, contains('This will be based on user input'));
      expect(prompt, contains('not checkbox'));
    }
  });

  test(
    'exercise logging prompt asks for complete per-set data in both modes',
    () {
      final now = DateTime(2026, 1, 2);
      for (final compact in [false, true]) {
        final prompt = AgentPrompt.buildSystemPrompt(
          now: now,
          tools: const [],
          compact: compact,
        );
        expect(prompt, contains('exercise name'));
        expect(
          prompt,
          anyOf(
            contains('number of sets'),
            contains('number of completed sets'),
          ),
          reason: 'compact=$compact',
        );
        expect(prompt, contains('reps'), reason: 'compact=$compact');
        expect(prompt, contains('weight'), reason: 'compact=$compact');
        expect(
          prompt,
          contains('work done for sets'),
          reason: 'compact=$compact',
        );
        expect(
          prompt,
          contains('rest between sets'),
          reason: 'compact=$compact',
        );
        expect(
          prompt,
          contains('duration_seconds'),
          reason: 'compact=$compact',
        );
        expect(prompt, contains('rest_seconds'), reason: 'compact=$compact');
        expect(prompt, contains('Never invent'), reason: 'compact=$compact');
      }
    },
  );

  test('API prompt requires external tools for food calorie lookups', () {
    final now = DateTime(2026, 1, 2);
    final apiPrompt = AgentPrompt.buildSystemPrompt(
      now: now,
      tools: const [],
      compact: false,
    );
    expect(apiPrompt, contains('In API mode, food energy must come from'));
    expect(apiPrompt, contains('Never use'));
    expect(apiPrompt, contains('rag_search, calculate_calories'));
    expect(apiPrompt, contains('set_food_calories'));
    expect(apiPrompt, contains('activity slot'));

    final localPrompt = AgentPrompt.buildSystemPrompt(
      now: now,
      tools: const [],
      compact: true,
    );
    expect(localPrompt, contains('To set kcal in a meal slot'));
  });
}
