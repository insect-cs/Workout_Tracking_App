import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/ai/local_model_service.dart';
import 'package:workout_app/ai/model_download_controller.dart';
import 'package:workout_app/screens/local_model_screen.dart';
import 'package:workout_app/services/local_store.dart';

void main() {
  setUp(() async {
    await LocalStore.instance.resetForTesting();
    // LocalModelService.initialize() awaits a path_provider platform channel
    // that never resolves inside the FakeAsync zone of a widget test. Warm it
    // here (real async) so the download path's initialize() call returns
    // immediately.
    await LocalModelService.instance.initialize();
  });

  /// Builds a controller whose download reports 50% once and then blocks on
  /// [gate] until the test completes it with a file path.
  (ModelDownloadController, Completer<String?>) makeController() {
    final gate = Completer<String?>();
    final controller = ModelDownloadController(
      downloadFn: ({
        required GemmaModel model,
        required String downloadUrl,
        required OnDownloadProgress? onProgress,
        CancelToken? cancelToken,
        String? hfToken,
      }) {
        onProgress?.call(
          const DownloadProgress(
            fraction: 0.5,
            bytesReceived: 500,
            totalBytes: 1000,
          ),
        );
        return gate.future;
      },
    );
    return (controller, gate);
  }

  Future<void> tapDownload(WidgetTester tester) async {
    final button = find.widgetWithText(ElevatedButton, 'Download').first;
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pump();
  }

  testWidgets(
    'download percentage stays visible across navigation away and back',
    (tester) async {
      tester.view.devicePixelRatio = 3.0;
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final (controller, gate) = makeController();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });

      await tester.pumpWidget(
        MaterialApp(home: LocalModelScreen(downloadController: controller)),
      );
      await tester.pumpAndSettle();

      await tapDownload(tester);

      // Percentage, filename, byte counts and the cancel controls are visible.
      // Cancel appears twice by design: inline on the model tile and in the
      // progress card.
      expect(find.text('50%'), findsWidgets);
      expect(
        find.text('Downloading gemma-4-E4B-it-Q4_K_M.gguf'),
        findsOneWidget,
      );
      expect(find.byTooltip('Cancel download'), findsWidgets);
      expect(controller.isDownloading, isTrue);

      // Navigate to a completely different page: the screen is disposed.
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: Text('Elsewhere'))),
      );
      await tester.pump();
      expect(controller.isDownloading, isTrue);

      // Come back: progress state was not lost.
      await tester.pumpWidget(
        MaterialApp(home: LocalModelScreen(downloadController: controller)),
      );
      await tester.pumpAndSettle();
      expect(find.text('50%'), findsWidgets);
      expect(find.byTooltip('Cancel download'), findsWidgets);
      expect(controller.isDownloading, isTrue);

      gate.complete('/models/fake.gguf');
      await tester.pumpAndSettle();
      expect(controller.isDownloading, isFalse);
    },
  );

  testWidgets(
    'download finishing while the screen is away still installs the model',
    (tester) async {
      tester.view.devicePixelRatio = 3.0;
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final (controller, gate) = makeController();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });

      await tester.pumpWidget(
        MaterialApp(home: LocalModelScreen(downloadController: controller)),
      );
      await tester.pumpAndSettle();
      await tapDownload(tester);
      expect(controller.isDownloading, isTrue);

      // Leave while the transfer is in flight.
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: Text('Elsewhere'))),
      );
      await tester.pump();

      // Finish with no screen mounted to observe it.
      gate.complete('/models/fake.gguf');
      await tester.pumpAndSettle();

      expect(controller.isDownloading, isFalse);
      expect(
        LocalModelService.instance.isInstalled(GemmaModel.gemma4_e4b_it),
        isTrue,
      );

      // Reopening the screen reflects the completed installation.
      await tester.pumpWidget(
        MaterialApp(home: LocalModelScreen(downloadController: controller)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Ready'), findsOneWidget);
      expect(find.text('Model installed'), findsOneWidget);
    },
  );
}
