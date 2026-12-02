/// Application-private TUI storage.
///
/// On native platforms a dedicated directory `<appPrivate>/tui/` is created
/// with four separated subdirectories:
///  - `execution_logs/`  (persisted execution records)
///  - `temp/`            (temporary tool outputs, per execution id)
///  - `cache/`           (cached external responses)
///  - `downloads/`       (temporary downloaded processing files)
///
/// On web there is no filesystem; a no-op stub is used (execution logs are
/// persisted in the separate TUI Hive box instead). Clear TUI Memory only ever
/// touches this `tui/` directory — never app data, models, RAG, secure storage
/// or tool definitions.
library;

export 'tui_storage_stub.dart' if (dart.library.io) 'tui_storage_io.dart';
