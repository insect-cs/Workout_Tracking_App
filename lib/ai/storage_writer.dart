import 'dart:typed_data';

/// Sink that persists a large payload incrementally, in bounded chunks.
///
/// Implementations must tolerate payloads of any size: browsers reject a
/// single `FileSystemWritableFileStream.write()` whose buffer exceeds the
/// supported range, so nothing may be assembled into one giant buffer.
abstract class StorageWriter {
  /// Appends [bytes] to the file being written.
  Future<void> write(Uint8List bytes);

  /// Finalizes the file, making everything written so far durable.
  Future<void> close();

  /// Aborts the write and throws away whatever was written so far.
  Future<void> discard();
}
