/// Platform-aware measurement of on-disk Hive storage used by the TUI log.
///
/// On native platforms the Hive box files are measured directly; on web the
/// browser owns storage accounting, so a stub reports zero.
library;

export 'tui_storage_usage_stub.dart' if (dart.library.io) 'tui_storage_usage_io.dart';
