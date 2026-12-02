import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/ai/local_model_service.dart';

/// Deterministic payload so the stored file can be verified byte for byte.
Uint8List makePayload(int length) =>
    Uint8List.fromList(List<int>.generate(length, (i) => i % 251));

void main() {
  late HttpServer server;
  late Directory workDir;
  late String baseUrl;

  /// Serves [totalBytes] in [chunkSize] pieces with a small delay between
  /// writes so the client observes a genuinely chunked transfer.
  Future<void> serve({
    required int totalBytes,
    int chunkSize = 64 * 1024,
    Duration delay = const Duration(milliseconds: 5),
    int? truncateAfter,
  }) async {
    server.listen((HttpRequest request) async {
      try {
        final payload = makePayload(totalBytes);
        request.response.contentLength = totalBytes;
        var sent = 0;
        final limit = truncateAfter ?? totalBytes;
        while (sent < limit) {
          final end = min(sent + chunkSize, limit);
          request.response.add(payload.sublist(sent, end));
          await request.response.flush();
          sent = end;
          if (delay > Duration.zero) {
            await Future<void>.delayed(delay);
          }
        }
        await request.response.close();
      } catch (_) {
        // Client cancelled mid-transfer; nothing to report.
      }
    });
    baseUrl = 'http://127.0.0.1:${server.port}';
  }

  setUpAll(() async {
    // Warm-up: path_provider is missing under flutter_test, so downloadDir
    // falls back to a relative folder - same as the web/test environment.
    await LocalModelService.instance.initialize();
    workDir = Directory(LocalModelService.instance.downloadDir);
  });

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (!await workDir.exists()) {
      await workDir.create(recursive: true);
    }
  });

  tearDown(() async {
    await server.close(force: true);
    if (await workDir.exists()) {
      await for (final entry in workDir.list()) {
        try {
          await entry.delete(recursive: true);
        } catch (_) {}
      }
    }
  });

  test('download streams chunks to disk and reports progress', () async {
    const total = 512 * 1024;
    await serve(totalBytes: total);

    final fractions = <double>[];
    final progress = <DownloadProgress>[];

    final saved = await downloadModel(
      model: GemmaModel.gemma4_e4b_it,
      downloadUrl: '$baseUrl/model.gguf',
      onProgress: (p) {
        fractions.add(p.fraction);
        progress.add(p);
      },
    );

    expect(saved, isNotNull);
    final file = File(saved!);
    expect(await file.exists(), isTrue);

    final bytes = await file.readAsBytes();
    expect(bytes.length, total);
    expect(bytes, makePayload(total));

    // Progress must be reported per chunk, not only once at the end.
    expect(fractions.length, greaterThan(1));
    for (var i = 1; i < fractions.length; i++) {
      expect(fractions[i], greaterThanOrEqualTo(fractions[i - 1]),
          reason: 'progress must never go backwards');
    }
    expect(fractions.last, 1.0);
    expect(progress.last.totalBytes, total);
    expect(progress.last.bytesReceived, total);
  });

  test('cancelling mid-download discards the partial file', () async {
    const total = 4 * 1024 * 1024;
    await serve(
      totalBytes: total,
      delay: const Duration(milliseconds: 20),
    );

    final token = CancelToken();
    var sawFirstChunk = false;

    final saved = await downloadModel(
      model: GemmaModel.gemma4_e4b_it,
      downloadUrl: '$baseUrl/model.gguf',
      cancelToken: token,
      onProgress: (p) {
        if (!sawFirstChunk && p.bytesReceived > 0) {
          sawFirstChunk = true;
          token.cancel();
        }
      },
    );

    expect(saved, isNull);
    expect(sawFirstChunk, isTrue);

    final file = File(
      '${LocalModelService.instance.downloadDir}/'
      'gemma-${GemmaModel.gemma4_e4b_it.name}.gguf',
    );
    expect(await file.exists(), isFalse,
        reason: 'a cancelled download must not leave a partial model behind');
  });

  test('a broken transfer throws and leaves no partial file', () async {
    const total = 1024 * 1024;
    await serve(
      totalBytes: total,
      delay: const Duration(milliseconds: 5),
      truncateAfter: 128 * 1024,
    );

    await expectLater(
      downloadModel(
        model: GemmaModel.gemma4_e4b_it,
        downloadUrl: '$baseUrl/model.gguf',
        onProgress: null,
      ),
      throwsA(isA<Exception>()),
    );

    final file = File(
      '${LocalModelService.instance.downloadDir}/'
      'gemma-${GemmaModel.gemma4_e4b_it.name}.gguf',
    );
    expect(await file.exists(), isFalse,
        reason: 'a failed download must not leave a partial model behind');
  });
}
