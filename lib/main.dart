import 'package:material_ui/material_ui.dart';

import 'app_controller.dart';
import 'data/document_detector.dart';
import 'data/local_store.dart';
import 'domain/document_crop.dart';
import 'ui/app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  paperDetector = OnnxDocumentDetector.instance.detect;
  try {
    final controller = AppController(await LocalStore.open());
    await controller.initialize();
    runApp(WordmarkApp(controller: controller));
  } catch (_) {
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
