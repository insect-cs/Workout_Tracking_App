import 'local_model_service.dart';

/// Fallback implementation of the local llama completion call.
///
/// Used on platforms without the native llama runtime (web). The real
/// implementation lives in `local_llama_runner_io.dart` behind the conditional
/// export in `local_llama_runner.dart`.
Future<String> runLocalLlamaCompletion({
  required String modelPath,
  required String prompt,
  required double temperature,
  required int maxTokens,
  List<String> stopSequences = const [],
  CancelToken? cancel,
}) async {
  throw LocalGenerationException(
    'Local LLM generation requires a native runtime.',
  );
}
