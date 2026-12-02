import 'package:flutter_llama/flutter_llama.dart';

import 'local_model_service.dart';

/// Native implementation of the local llama completion call backed by the
/// `flutter_llama` platform channel (llama.cpp runtime).
Future<String> runLocalLlamaCompletion({
  required String modelPath,
  required String prompt,
  required double temperature,
  required int maxTokens,
  List<String> stopSequences = const [],
  CancelToken? cancel,
}) async {
  if (cancel?.isCancelled ?? false) {
    throw const LocalGenerationException('Generation cancelled');
  }

  final llama = FlutterLlama.instance;
  final loaded = await llama.loadModel(
    LlamaConfig(
      modelPath: modelPath,
      nThreads: 4,
      nGpuLayers: 0,
      contextSize: 2048,
      batchSize: 512,
      useGpu: true,
      verbose: false,
    ),
  );
  if (!loaded) {
    throw const LocalGenerationException('Could not load the local model.');
  }
  if (cancel?.isCancelled ?? false) {
    throw const LocalGenerationException('Generation cancelled');
  }

  final response = await llama.generate(
    GenerationParams(
      prompt: prompt,
      temperature: temperature,
      topP: 0.95,
      topK: 40,
      maxTokens: maxTokens,
      repeatPenalty: 1.1,
      stopSequences: stopSequences,
    ),
  );
  return response.text;
}
