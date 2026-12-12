import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import 'package:workout_app/ai/ai_mode.dart';
import 'package:workout_app/agent/agent_history_store.dart';
import 'package:workout_app/agent/agent_message.dart';
import 'package:workout_app/agent/tui_execution.dart';
import 'package:workout_app/screens/agent_chat_screen.dart';
import 'package:workout_app/services/api_key_service.dart';
import 'package:workout_app/services/local_store.dart';

Future<void> seedBothModes() async {
  await ApiKeyStore.instance.addKey('test-key', AiEndpoint.presets.first);
  await LocalStore.instance.write(
    'workout_app.installed_models_v2.0',
    jsonEncode({
      'id': 0,
      'path': '/tmp/gemma.gguf',
      'sizeMb': 6144,
      'version': '1.0.0',
      'installedAt': DateTime.now().toIso8601String(),
    }),
  );
}

void main() {
  setUpAll(() async {
    final dir = await Directory.systemTemp.createTemp('agent_chat_test');
    Hive.init(dir.path);
  });

  setUp(() async {
    await AgentHistoryStore.instance.resetForTesting();
    await TuiExecutionMonitor.instance.resetForTesting();
    await LocalStore.instance.resetForTesting();
    // The secure-storage platform channel has no implementation in widget
    // tests; without this the first agent turn would wait on it forever.
    await ApiKeyStore.instance.resetForTesting();
    AiModeController.instance.resetForTesting();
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

  testWidgets('user request and assistant response each offer a copy action', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') return null;
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await tester.pumpWidget(const MaterialApp(home: AgentChatScreen()));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'copy me please');
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byTooltip('Copy message'), findsNWidgets(2));

    await tester.tap(find.byTooltip('Copy message').first);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('copied'), findsWidgets);
  });

  testWidgets('clearing the persisted history also clears an open chat',
      (tester) async {
    await AgentHistoryStore.instance.save(
      AgentChatHistory(
        messages: [
          AgentChatMessage(
            id: 'old',
            role: ChatRole.user,
            text: 'old deleted-session message',
            createdAt: DateTime(2026, 1, 2),
          ),
        ],
        mode: 'api',
      ),
    );

    await tester.pumpWidget(const MaterialApp(home: AgentChatScreen()));
    await tester.pumpAndSettle();
    expect(find.text('old deleted-session message'), findsOneWidget);

    final version = AgentHistoryStore.clearVersion.value;
    await AgentHistoryStore.instance.clear();
    await tester.pumpAndSettle();

    expect(AgentHistoryStore.clearVersion.value, version + 1);
    expect(find.text('old deleted-session message'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('switching between API and Local mode in the app bar works', (
    tester,
  ) async {
    await seedBothModes();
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

  testWidgets('chat does not overflow on a narrow phone in either mode',
      (tester) async {
    tester.view.physicalSize = const Size(390, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await seedBothModes();

    await tester.pumpWidget(const MaterialApp(home: AgentChatScreen()));
    await tester.pumpAndSettle();

    // A long user bubble previously pushed the copy button past its maxWidth.
    await tester.enterText(
      find.byType(TextField),
      'Add 2 eggs to breakfast and set calories from USDA please',
    );
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();

    // Local mode adds a status chip that overflowed the app bar by ~19px.
    await tester.tap(find.byType(DropdownButton<AiMode>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Local (Offline)').last);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Switched to Local mode.'), findsOneWidget);
  });

  testWidgets('selecting Local without a model shows an error and stays on API', (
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
    expect(find.textContaining('No local model is installed'), findsOneWidget);
    expect(AiModeController.instance.mode, AiMode.api);
    expect(find.text('Switched to Local mode.'), findsNothing);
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
