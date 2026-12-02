import 'dart:typed_data';

import 'storage_writer.dart';

Future<void> deleteFromOpfs(String fileName) async {}

Future<void> writeToOpfs(String fileName, Uint8List bytes) async {}

/// Native platforms never touch OPFS: every call site is guarded by `kIsWeb`.
Future<StorageWriter> openOpfsWriter(String fileName) async {
  throw UnsupportedError('OPFS is only available on the web');
}
