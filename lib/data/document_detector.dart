import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import '../domain/document_crop.dart';

/// On-device document corner detector backed by the bundled DocAligner
/// (`lcnet100`) ONNX model. Runs completely offline on Android and macOS.
class OnnxDocumentDetector {
  static const modelAsset = 'assets/models/lcnet100_h_e_bifpn_256_fp32.onnx';
  static final instance = OnnxDocumentDetector();

  final OnnxRuntime _runtime;
  OrtSession? _session;
  Future<OrtSession?>? _loading;

  OnnxDocumentDetector([OnnxRuntime? runtime])
    : _runtime = runtime ?? OnnxRuntime();

  Future<OrtSession?> _loadSession() {
    if (_session != null) return Future.value(_session);
    return _loading ??= () async {
      try {
        final session = await _runtime.createSessionFromAsset(modelAsset);
        _session = session;
        return session;
      } on MissingPluginException {
        return null;
      } catch (e) {
        debugPrint('[Wordmark Crop] ONNX model load failed: $e');
        return null;
      } finally {
        _loading = null;
      }
    }();
  }

  /// Runs DocAligner on [bytes] and returns its normalized 4 corners.
  /// Returns `usedModel: false` if the ONNX runtime is unavailable so the
  /// caller can fall back to the heuristic detector.
  Future<PaperDetectionResult> detect(Uint8List bytes) async {
    final session = await _loadSession();
    if (session == null) return (usedModel: false, corners: null);

    OrtValue? input;
    Map<String, OrtValue>? outputs;
    try {
      final tensor = await compute(prepareDocAlignerInput, bytes);
      input = await OrtValue.fromList(tensor, const [
        1,
        3,
        docAlignerInputSize,
        docAlignerInputSize,
      ]);
      final inputName = session.inputNames.isNotEmpty
          ? session.inputNames.first
          : 'img';
      outputs = await session.run({inputName: input});
      if (outputs.isEmpty) return (usedModel: true, corners: null);
      final out = outputs['heatmap'] ?? outputs.values.first;
      final shape = out.shape;
      if (shape.length != 4 || shape[1] != 4) {
        return (usedModel: true, corners: null);
      }
      final flat = await out.asFlattenedList();
      final corners = decodeDocAlignerHeatmap(
        flat.cast<num>(),
        shape[2],
        shape[3],
      );
      return (usedModel: true, corners: corners);
    } on MissingPluginException {
      return (usedModel: false, corners: null);
    } catch (e) {
      debugPrint('[Wordmark Crop] ONNX inference failed: $e');
      return (usedModel: false, corners: null);
    } finally {
      await input?.dispose();
      if (outputs != null) {
        for (final v in outputs.values) {
          await v.dispose();
        }
      }
    }
  }
}
