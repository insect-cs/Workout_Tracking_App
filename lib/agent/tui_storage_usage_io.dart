import 'dart:io';

/// Sums the real bytes of a Hive box and its lock file.
Future<int> tuiStorageBytes(String boxPath) async {
  try {
    final file = File(boxPath);
    if (!file.existsSync()) return 0;
    var total = file.lengthSync();
    final parent = file.parent;
    final base = file.uri.pathSegments.last.split('.').first;
    if (parent.existsSync()) {
      for (final entity in parent.listSync()) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (name.startsWith(base) && name != file.uri.pathSegments.last) {
          total += entity.lengthSync();
        }
      }
    }
    return total;
  } catch (_) {
    return 0;
  }
}
