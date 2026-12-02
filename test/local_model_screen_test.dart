import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/ai/ai_mode.dart';
import 'package:workout_app/screens/local_model_screen.dart';
import 'package:workout_app/services/api_key_service.dart';
import 'package:workout_app/services/local_store.dart';

void main() {
  setUp(() async {
    await LocalStore.instance.resetForTesting();
    await ApiKeyStore.instance.resetForTesting();
    AiModeController.instance.resetForTesting();
  });

  testWidgets('API and LOCAL chips change the real global mode and persist it', (
    tester,
  ) async {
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
    await tester.pumpWidget(const MaterialApp(home: LocalModelScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilterChip, 'LOCAL'));
    await tester.pumpAndSettle();

    expect(AiModeController.instance.mode, AiMode.local);
    expect(
      LocalStore.instance.readString('workout_app.ai_mode.v1'),
      'local',
    );
    final localChip = find.widgetWithText(FilterChip, 'LOCAL')
        .evaluate()
        .single
        .widget as FilterChip;
    expect(localChip.selected, isTrue);

    await tester.tap(find.widgetWithText(FilterChip, 'API'));
    await tester.pumpAndSettle();

    expect(AiModeController.instance.mode, AiMode.api);
    expect(
      LocalStore.instance.readString('workout_app.ai_mode.v1'),
      'api',
    );
  });

  testWidgets('a chip with an unmet prerequisite shows an error, no false switch', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: LocalModelScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilterChip, 'LOCAL'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('No local model is installed'), findsOneWidget);
    expect(AiModeController.instance.mode, AiMode.api);
    final localChip = find.widgetWithText(FilterChip, 'LOCAL')
        .evaluate()
        .single
        .widget as FilterChip;
    expect(localChip.selected, isFalse);
  });

  testWidgets('catalog tiles lay out at phone width without infinite width', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 3.0;
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(MaterialApp(home: const LocalModelScreen()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Available models'), findsOneWidget);
    expect(find.text('Gemma 4 E4B'), findsOneWidget);
    expect(find.text('Gemma 4 E2B'), findsOneWidget);
    expect(find.text('Qwen 3.5 4B'), findsOneWidget);
  });

  testWidgets('narrow tile keeps download and import buttons usable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 3.0;
    tester.view.physicalSize = const Size(320 * 3, 844 * 3);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(MaterialApp(home: const LocalModelScreen()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Download'), findsWidgets);
    expect(find.text('Import .gguf'), findsWidgets);
  });
}
