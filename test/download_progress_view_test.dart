import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/screens/local_model_screen.dart';

void main() {
  Widget wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

  testWidgets(
    'download progress shows filename, file size, network speed and cancel',
    (tester) async {
      var cancelled = false;
      await tester.pumpWidget(
        wrap(
          DownloadProgressView(
            fileName: 'gemma-4-E4B-it-Q4_K_M.gguf',
            progress: 0.5,
            bytesReceived: 512 * 1024 * 1024, // 512.0 MB
            totalBytes: 3 * 1024 * 1024 * 1024, // 3.00 GB
            speedBps: 2 * 1024 * 1024, // 2.00 MB/s
            onCancel: () => cancelled = true,
          ),
        ),
      );

      expect(tester.takeException(), isNull);

      // Filename being downloaded.
      expect(
        find.text('Downloading gemma-4-E4B-it-Q4_K_M.gguf'),
        findsOneWidget,
      );

      // Download percentage is prominently visible.
      expect(find.text('50%'), findsOneWidget);

      // File size: received / total, plus network speed.
      expect(find.textContaining('512.0 MB / 3.00 GB'), findsOneWidget);
      expect(find.textContaining('2.00 MB/s'), findsOneWidget);

      // Progress bar reflects the reported fraction.
      final indicator = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(indicator.value, 0.5);

      // Cross button cancels the download.
      await tester.tap(find.byTooltip('Cancel download'));
      expect(cancelled, isTrue);
    },
  );

  testWidgets('progress view degrades gracefully when total size is unknown', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        DownloadProgressView(
          fileName: null,
          progress: 0,
          bytesReceived: 0,
          totalBytes: null,
          speedBps: 0,
          onCancel: () {},
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('Downloading model'), findsOneWidget);
    expect(find.text('0%'), findsOneWidget);
    expect(find.textContaining('Unknown size'), findsOneWidget);
    expect(find.textContaining('0 KB/s'), findsOneWidget);
  });
}
