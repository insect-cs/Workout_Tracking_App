import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/ai/local_model_service.dart';

void main() {
  test('initialize survives a missing path_provider channel', () async {
    // flutter_test has no path_provider platform implementation, so this
    // mirrors the web/test case where getApplicationSupportDirectory throws
    // MissingPluginException.
    await LocalModelService.instance.initialize();

    expect(LocalModelService.instance.downloadDir, isNotEmpty);
    expect(LocalModelService.instance.hasInstalledModel, isFalse);
  });
}
