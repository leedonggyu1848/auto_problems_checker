import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app_controller.dart';
import 'data/diagnostic_log.dart';
import 'data/document_detector.dart';
import 'data/local_store.dart';
import 'domain/document_crop.dart';
import 'ui/app.dart';

Future<void> main() {
  final diagnostics = DiagnosticLog(() async {
    final dir = await getApplicationSupportDirectory();
    return Directory('${dir.path}/wordmark-diagnostics');
  });
  return diagnostics.session.run(() => _start(diagnostics));
}

Future<void> _start(DiagnosticLog diagnostics) async {
  final trace = diagnostics.session;
  final flutterHandler = FlutterError.onError;
  FlutterError.onError = (details) {
    trace.reportError(DiagnosticStage.framework, details.exception);
    flutterHandler?.call(details);
  };
  final dispatcher = PlatformDispatcher.instance;
  final platformHandler = dispatcher.onError;
  dispatcher.onError = (error, stack) {
    trace.reportError(DiagnosticStage.uncaught, error);
    return platformHandler?.call(error, stack) ?? false;
  };
  final startup = trace.start(DiagnosticStage.startup);
  try {
    WidgetsFlutterBinding.ensureInitialized();
    paperDetector = OnnxDocumentDetector.instance.detect;
    final openStore = trace.start(DiagnosticStage.openStore);
    final LocalStore store;
    try {
      store = await LocalStore.open();
      openStore.succeed();
    } catch (_) {
      openStore.fail(DiagnosticFailure.storage);
      rethrow;
    }
    final controller = AppController(store, diagnostics: diagnostics);
    await controller.initialize();
    runApp(WordmarkApp(controller: controller));
    startup.succeed();
  } catch (_) {
    startup.fail(DiagnosticFailure.unexpected);
    runApp(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Text(
                '저장된 데이터와 백업을 열지 못했습니다. 복구를 위해 state.corrupt 파일을 보존했습니다. 앱 데이터를 삭제하지 말고 저장 공간과 파일 권한을 확인한 뒤 앱을 다시 실행하세요.',
              ),
            ),
          ),
        ),
      ),
    );
  }
}
