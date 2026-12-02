import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/ai/byte_chunks.dart';

void main() {
  test('small payloads are yielded unchanged', () {
    final bytes = Uint8List(1024);
    final slices = sliceBytes(bytes).toList();

    expect(slices, hasLength(1));
    expect(identical(slices.single, bytes), isTrue);
  });

  test('large payloads are split into bounded slices that reassemble', () {
    final size = maxStorageWriteBytes * 2 + 1234;
    final bytes = Uint8List(size);
    for (var i = 0; i < size; i++) {
      bytes[i] = i % 251;
    }

    final slices = sliceBytes(bytes).toList();

    expect(slices.length, 3);
    expect(slices.every((s) => s.length <= maxStorageWriteBytes), isTrue);
    expect(slices.map((s) => s.length).toList(),
        [maxStorageWriteBytes, maxStorageWriteBytes, 1234]);

    // Slicing must not copy: writes through a slice are visible in the
    // original payload.
    slices.first[0] = 42;
    expect(bytes[0], 42);
    slices.first[0] = 0 % 251;

    final reassembled = Uint8List(size);
    var offset = 0;
    for (final slice in slices) {
      reassembled.setRange(offset, offset + slice.length, slice);
      offset += slice.length;
    }
    expect(reassembled, bytes);
  });
}
