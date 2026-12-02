import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import 'package:workout_app/ai/ai_mode.dart';
import 'package:workout_app/screens/agent_chat_screen.dart';
import 'package:workout_app/services/api_key_service.dart';
import 'package:workout_app/services/local_store.dart';

void main() {
  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('agent_chat_test');
    Hive.init(dir.path);
  });

  setUp(() async {
    await LocalStore.instance.resetForTesting();
    // The secure-storage platform channel has no implementation in widget
    // tests; without this the first agent turn would wait on it forever.
    await ApiKeyStore.instance.resetForTesting();
  });

  testWidgets('typing a message and tapping send shows the user bubble and a reply', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: AgentChatScreen()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);

    await tester.enterText(find.byType(TextField), 'hello agent');
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // The user message must be taken and rendered.
    expect(find.text('hello agent'), findsWidgets);
    // The agent must produce some reply (even a readiness/error message).
    expect(find.textContaining('API key'), findsWidgets);
  });

  testWidgets('tapping a suggestion prompt sends it to the agent', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AgentChatScreen()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);

    await tester.tap(find.text("Log today's workout"));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text("Log today's workout"), findsWidgets);
    expect(find.textContaining('API key'), findsWidgets);
  });

  testWidgets('switching between API and Local mode in the app bar works', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: AgentChatScreen()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);

    await tester.tap(find.byType(DropdownButton<AiMode>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Local (Offline)').last);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Switched to Local mode.'), findsOneWidget);

    await tester.tap(find.byType(DropdownButton<AiMode>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('API (Online)').last);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Switched to API mode.'), findsOneWidget);
  });

  testWidgets('local status chip reports No model when nothing is installed', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: AgentChatScreen()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);

    await tester.tap(find.byType(DropdownButton<AiMode>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Local (Offline)').last);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('No model'), findsOneWidget);
  });

  testWidgets('local status chip reports Ready once an imported model is registered', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: AgentChatScreen()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);

    // Simulate an imported .gguf: install metadata persisted in LocalStore.
    await LocalStore.instance.write(
      'workout_app.installed_models_v2.0',
      jsonEncode({
        'id': 0,
        'path': '/tmp/gemma-4-E4B-it-Q4_K_M.gguf',
        'sizeMb': 6144,
        'version': '1.0.0',
        'installedAt': DateTime.now().toIso8601String(),
      }),
    );

    await tester.tap(find.byType(DropdownButton<AiMode>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Local (Offline)').last);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Ready'), findsOneWidget);
  });
}
