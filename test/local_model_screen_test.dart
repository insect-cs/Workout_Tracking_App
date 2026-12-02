import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/screens/local_model_screen.dart';
import 'package:workout_app/services/local_store.dart';

void main() {
  setUp(() async {
    await LocalStore.instance.resetForTesting();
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
