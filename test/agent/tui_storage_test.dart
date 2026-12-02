import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/agent/tui_storage_io.dart';

void main() {
  late Directory appPrivate;
  late TuiStorageService storage;

  setUp(() async {
    appPrivate = await Directory.systemTemp.createTemp('tui_app');
    storage = TuiStorageService(baseDir: appPrivate);
    await storage.ensureInitialized();
  });

  tearDown(() async {
    try {
      await appPrivate.delete(recursive: true);
    } catch (_) {}
  });

  test('creates dedicated tui dir with separated subdirectories', () {
    expect(Directory(storage.rootPath).existsSync(), isTrue);
    expect(Directory(storage.executionLogsDir).existsSync(), isTrue);
    expect(Directory(storage.tempDir).existsSync(), isTrue);
    expect(Directory(storage.cacheDir).existsSync(), isTrue);
    expect(Directory(storage.downloadsDir).existsSync(), isTrue);
    expect(storage.rootPath.endsWith('tui'), isTrue);
    // Not at appPrivate root; separated.
    expect(storage.executionLogsDir, isNot(appPrivate.path));
  });

  test('reports actual storage usage in bytes', () async {
    expect(await storage.storageBytes(), 0);
    await File('${storage.cacheDir}/x.json').writeAsString('a' * 100);
    await File('${storage.executionLogsDir}/1.json').writeAsString('{}');
    final bytes = await storage.storageBytes();
    expect(bytes, greaterThanOrEqualTo(100));
  });

  test('clear tui memory clears logs/temp/cache/downloads only', () async {
    await File('${storage.executionLogsDir}/a.json').writeAsString('{}');
    await File('${storage.cacheDir}/a.json').writeAsString('x');
    await File('${storage.downloadsDir}/a.bin').writeAsBytes([1, 2, 3]);
    final tempExec = await storage.tempForExecution('exec-1');
    await File('${tempExec.path}/out.txt').writeAsString('tmp');
    storage.unregisterActive('exec-1');

    // Create user data OUTSIDE tui/.
    final models = Directory('${appPrivate.path}/models');
    await models.create();
    await File('${models.path}/gemma.gguf').writeAsBytes([9, 9, 9, 9]);
    await File('${appPrivate.path}/kb.hive').writeAsString('kb');
    await File('${appPrivate.path}/workout_app_local_v1').writeAsString('data');
    await File('${appPrivate.path}/secure').writeAsString('secret');

    await storage.clearTuiMemory();

    expect(Directory(storage.executionLogsDir).listSync(), isEmpty);
    expect(Directory(storage.cacheDir).listSync(), isEmpty);
    expect(Directory(storage.downloadsDir).listSync(), isEmpty);
    expect(Directory(storage.tempDir).listSync(), isEmpty);
    // Never deletes outside tui/.
    expect(File('${models.path}/gemma.gguf').existsSync(), isTrue);
    expect(File('${appPrivate.path}/kb.hive').existsSync(), isTrue);
    expect(File('${appPrivate.path}/workout_app_local_v1').existsSync(), isTrue);
    expect(File('${appPrivate.path}/secure').existsSync(), isTrue);
  });

  test('cleanup does not run while an execution is active', () async {
    final tempExec = await storage.tempForExecution('exec-active');
    final file = File('${tempExec.path}/work.txt');
    await file.writeAsString('x');

    // Active: not removed.
    await storage.cleanupExecutionTemp('exec-active');
    expect(file.existsSync(), isTrue);

    // Clear-all preserves active temp.
    await storage.clearTuiMemory();
    expect(file.existsSync(), isTrue);

    // After completion it is cleaned.
    storage.unregisterActive('exec-active');
    await storage.cleanupExecutionTemp('exec-active');
    expect(Directory(tempExec.path).existsSync(), isFalse);
  });

  test('per-execution temp dirs are separate', () async {
    final a = await storage.tempForExecution('exec-a');
    final b = await storage.tempForExecution('exec-b');
    expect(a.path, isNot(b.path));
    storage.unregisterActive('exec-a');
    storage.unregisterActive('exec-b');
    await storage.cleanupExecutionTemp('exec-a');
    expect(Directory(a.path).existsSync(), isFalse);
    expect(Directory(b.path).existsSync(), isTrue);
  });

  test('cached external responses round-trip', () async {
    await storage.writeCached('k', '{"a":1}');
    expect(await storage.readCached('k'), '{"a":1}');
    await storage.clearTuiMemory();
    expect(await storage.readCached('k'), isNull);
  });
}
