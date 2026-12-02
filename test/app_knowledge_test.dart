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

  test('KB contains app navigation guides and retrieves the matching screen',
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
  });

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
}
