import 'dart:typed_data';

/// Upper bound for a single storage write.
///
/// Browsers reject `FileSystemWritableFileStream.write()` calls whose
/// ArrayBuffer exceeds the supported range, so payloads (multi-GB model
/// files) are always handed over in slices no larger than this.
const int maxStorageWriteBytes = 64 * 1024 * 1024;

/// Splits [bytes] into slices of at most [maxSize] bytes.
///
/// Small payloads are yielded unchanged; larger ones become
/// [Uint8List.sublistView] windows, so slicing never copies.
Iterable<Uint8List> sliceBytes(
  Uint8List bytes, [
  int maxSize = maxStorageWriteBytes,
]) sync* {
  if (bytes.length <= maxSize) {
    yield bytes;
    return;
  }
  for (var offset = 0; offset < bytes.length; offset += maxSize) {
    final remaining = bytes.length - offset;
    yield Uint8List.sublistView(
      bytes,
      offset,
      remaining > maxSize ? offset + maxSize : bytes.length,
    );
  }
}
