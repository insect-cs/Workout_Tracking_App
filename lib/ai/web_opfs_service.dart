import 'dart:js_interop';
import 'dart:typed_data';

import 'byte_chunks.dart';
import 'storage_writer.dart';

@JS('navigator.storage.getDirectory')
external JSPromise<JSAny> _getDirectory();

extension type _OPFSRoot(JSObject _) implements JSObject {
  external JSPromise<JSAny> getFileHandle(String name, JSObject options);
  external JSPromise<JSAny?> removeEntry(String name, JSObject options);
}

extension type _FileHandle(JSObject _) implements JSObject {
  external JSPromise<JSAny> createWritable();
}

extension type _Writable(JSObject _) implements JSObject {
  external JSPromise<JSAny?> write(JSAny data);
  external JSPromise<JSAny?> close();
  external JSPromise<JSAny?> abort();
}

Future<dynamic> getOpfsRoot() async => await _getDirectory().toDart;

/// Opens [fileName] for incremental writing.
///
/// Every payload is handed to the browser one bounded slice at a time, so
/// callers can stream files of any size without ever exceeding the supported
/// `ArrayBuffer` range of a single `write()` call.
Future<StorageWriter> openOpfsWriter(String fileName) async {
  final root = await getOpfsRoot() as _OPFSRoot;
  final existed = await _opfsFileExists(root, fileName);
  final handle = await root
      .getFileHandle(fileName, {'create': true}.jsify() as JSObject)
      .toDart;
  final writable =
      await (handle as _FileHandle).createWritable().toDart as _Writable;
  return _OpfsWriter(fileName, writable, existedBefore: existed);
}

Future<bool> _opfsFileExists(_OPFSRoot root, String name) async {
  try {
    await root.getFileHandle(name, {'create': false}.jsify() as JSObject).toDart;
    return true;
  } catch (_) {
    return false;
  }
}

/// Writes an already-buffered payload to OPFS in bounded slices.
Future<void> writeToOpfs(String fileName, Uint8List bytes) async {
  final writer = await openOpfsWriter(fileName);
  try {
    await writer.write(bytes);
    await writer.close();
  } catch (_) {
    await writer.discard();
    rethrow;
  }
}

Future<void> deleteFromOpfs(String fileName) async {
  final root = await getOpfsRoot() as _OPFSRoot;
  await root
      .removeEntry(fileName, {'recursive': false}.jsify() as JSObject)
      .toDart;
}

class _OpfsWriter implements StorageWriter {
  _OpfsWriter(this._fileName, this._writable, {required this.existedBefore});

  final String _fileName;
  final _Writable _writable;
  final bool existedBefore;
  bool _finished = false;

  @override
  Future<void> write(Uint8List bytes) async {
    if (_finished) return;
    for (final slice in sliceBytes(bytes)) {
      await _writable.write(slice.toJS).toDart;
    }
  }

  @override
  Future<void> close() async {
    if (_finished) return;
    _finished = true;
    await _writable.close().toDart;
  }

  @override
  Future<void> discard() async {
    if (_finished) return;
    _finished = true;
    // Only `close()` commits buffered data to the file, so aborting the
    // stream leaves any pre-existing file untouched. A file this writer
    // created from scratch is removed so no empty husk is left behind.
    try {
      await _writable.abort().toDart;
    } catch (_) {}
    if (!existedBefore) {
      try {
        await deleteFromOpfs(_fileName);
      } catch (_) {}
    }
  }
}
