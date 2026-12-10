import 'dart:io';

import 'package:flutter/services.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';

import 'diagnostic_log.dart';

/// Empty results mean cancellation; failures are allowed to reach the fallback.
class DocumentPhotoScanner {
  Future<List<Uint8List>> scan({required int pageLimit}) async {
    if (pageLimit <= 0) return [];
    final scanner = DocumentScanner(
      options: DocumentScannerOptions(
        documentFormats: {DocumentFormat.jpeg},
        mode: ScannerMode.base,
        pageLimit: pageLimit,
        isGalleryImport: false,
      ),
    );
    try {
      final result = await scanner.scanDocument();
      return [
        for (final path in result.images ?? <String>[])
          await File(path).readAsBytes(),
      ];
    } on PlatformException catch (e) {
      // The Android plugin uses its TAG as the code for all errors.
      if (e.message == 'Operation cancelled') return [];
      rethrow;
    } finally {
      try {
        await scanner.close();
      } on PlatformException {
        DiagnosticTrace.current?.warn(
          DiagnosticStage.closeScanner,
          DiagnosticFailure.platform,
        );
        // Cleanup failure must not turn cancellation into another camera launch.
      }
    }
  }
}
