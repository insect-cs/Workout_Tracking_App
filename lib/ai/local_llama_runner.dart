export 'local_llama_runner_stub.dart'
    if (dart.library.io) 'local_llama_runner_io.dart';

import 'local_model_service.dart';

/// Abstraction over the on-device llama.cpp completion call.
typedef LocalLlamaCompletion = Future<String> Function({
  required String modelPath,
  required String prompt,
  required double temperature,
  required int maxTokens,
  List<String> stopSequences,
  CancelToken? cancel,
});
