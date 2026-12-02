import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/ai/ai_generator.dart';
import 'package:workout_app/ai/ai_mode.dart';
import 'package:workout_app/services/api_key_service.dart';
import 'package:workout_app/services/local_store.dart';
import 'package:workout_app/agent/agent_controller.dart';
import 'package:workout_app/agent/agent_llm.dart';
import 'package:workout_app/agent/agent_message.dart';

class RecordingAiGenerator extends AiTextGenerator {
  RecordingAiGenerator(this.text, {this.error});

  final String text;
  final Object? error;
  int calls = 0;
  String? lastPrompt;
  String? lastSystem;
  bool? lastJson;
  double? lastTemperature;
  Duration? lastTimeout;

  @override
  String get modeLabel => 'Test';

  @override
  AiMode get mode => AiMode.api;

  @override
  Future<AiResult> generate(
    String prompt, {
    String? system,
    bool json = false,
    double? temperature,
    Duration? timeout,
  }) async {
    calls++;
    lastPrompt = prompt;
    lastSystem = system;
    lastJson = json;
    lastTemperature = temperature;
    lastTimeout = timeout;
    if (error != null) throw error!;
    return AiResult(
      text: text,
      mode: AiMode.api,
      modelName: 'test-model',
      durationMs: 1,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await LocalStore.instance.resetForTesting();
    await ApiKeyStore.instance.resetForTesting();
    AiModeController.instance.resetForTesting();
  });

  test('ApiAgentLlm completes through the online generator with agent settings', () async {
    final generator = RecordingAiGenerator('{"reply":"ok"}');
    final llm = ApiAgentLlm(generator: generator);

    expect(llm.mode, AiMode.api);
    expect(llm.isLocal, isFalse);
    expect(llm.unavailableReason, isNotNull);

    final ready = await llm.isReady();
    expect(ready, isFalse); // No API key configured in tests.

    final result = await llm.complete('hello', system: 'be brief');
    expect(result, '{"reply":"ok"}');
    expect(generator.calls, 1);
    expect(generator.lastPrompt, 'hello');
    expect(generator.lastSystem, 'be brief');
    expect(generator.lastJson, isTrue);
    expect(generator.lastTemperature, 0.2);
    expect(generator.lastTimeout, const Duration(seconds: 60));
  });

  test('ApiAgentLlm maps backend failures through AiJson.friendlyError', () async {
    final generator = RecordingAiGenerator('unused', error: Exception('boom'));
    final llm = ApiAgentLlm(generator: generator);

    await expectLater(
      llm.complete('hello'),
      throwsA(isA<AgentLlmException>()),
    );
    expect(generator.lastJson, isTrue);
    expect(generator.lastTemperature, 0.2);
  });

  test('ApiAgentLlm reports ready when an API key is configured', () async {
    final store = ApiKeyStore.instance;
    await store.addKey('test-key', AiEndpoint.presets.first);
    await store.setActive(store.entries.last.id);
    final llm = ApiAgentLlm();
    expect(await llm.isReady(), isTrue);
  });

  test('LocalAgentLlm is not ready without an installed model', () async {
    final llm = LocalAgentLlm();
    expect(llm.mode, AiMode.local);
    expect(llm.isLocal, isTrue);
    final ready = await llm.isReady();
    expect(ready, isFalse);
    expect(llm.unavailableReason, isNotNull);

    await expectLater(
      llm.complete('hello'),
      throwsA(
        isA<AgentLlmException>()
            .having((e) => e.message, 'message', contains('No local model')),
      ),
    );
  });

  test('LocalAgentLlm treats a registered imported model as installed', () async {
    // Simulates the user having imported a .gguf: install metadata is persisted
    // under `workout_app.installed_models_v2.<gemmaIndex>`.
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

    final llm = LocalAgentLlm();
    expect(llm.hasInstalledModel, isTrue);
    final ready = await llm.isReady();
    expect(ready, isTrue);
    expect(llm.unavailableReason, isNull);
  });

  test('AgentController selects and syncs the chat AI mode', () async {
    // Both selectors must be genuinely satisfiable before they can switch.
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
    final controller = AgentController();

    expect(controller.mode, AiMode.api);
    expect(controller.modeController.mode, AiMode.api);

    await controller.setMode(AiMode.local);
    expect(controller.mode, AiMode.local);
    expect(AiModeController.instance.mode, AiMode.local);
    expect(controller.messages.last.role, ChatRole.system);
    expect(controller.messages.last.text, 'Switched to Local mode.');

    await controller.setMode(AiMode.api);
    expect(controller.mode, AiMode.api);
    expect(AiModeController.instance.mode, AiMode.api);
    expect(controller.messages.last.text, 'Switched to API mode.');
  });

  test('a mode without its prerequisite throws and keeps the active mode', () async {
    final controller = AgentController();

    await expectLater(
      controller.setMode(AiMode.local),
      throwsA(
        isA<AiModeUnavailable>().having(
          (error) => error.message,
          'message',
          contains('No local model'),
        ),
      ),
    );
    expect(controller.mode, AiMode.api);
    expect(AiModeController.instance.mode, AiMode.api);
    expect(controller.service!.llm.mode, AiMode.api);
  });

  test('AgentController follows mode changes made outside the chat', () async {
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
    final controller = AgentController();

    await AiModeController.instance.requestMode(AiMode.local);
    expect(controller.mode, AiMode.local);
    expect(controller.service!.llm.mode, AiMode.local);

    await AiModeController.instance.requestMode(AiMode.api);
    expect(controller.mode, AiMode.api);
    expect(controller.service!.llm.mode, AiMode.api);
  });

  test('AgentController creates its backend lazily so sends work before any mode switch', () async {
    final controller = AgentController();

    // Before a mode switch / persisted-mode restore runs, the controller must
    // still hand the agent a usable service, otherwise sends are dropped.
    expect(controller.service, isNotNull);
    expect(controller.service!.llm.mode, AiMode.api);
  });
}
