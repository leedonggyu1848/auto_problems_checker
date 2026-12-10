import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:gal/gal.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'diagnostic_log.dart';
import 'local_store.dart';

const _permissionDenied = '저장 권한이 거부되었습니다. 기기 설정에서 Wordmark의 권한을 허용해 주세요.';

Future<String> exportPhotos({
  required List<String> paths,
  required String name,
  required int? page,
  required bool share,
  required Rect shareOrigin,
  DiagnosticTrace? diagnostics,
}) async {
  final trace = diagnostics ?? DiagnosticTrace.current;
  final stage = share
      ? DiagnosticStage.sharePhotos
      : DiagnosticStage.exportPhotos;
  Directory? batch;
  var keepCopies = false;
  var saved = 0;
  final pages = page == null ? List.generate(paths.length, (i) => i) : [page];
  try {
    final cache = await getTemporaryDirectory();
    final root = await Directory('${cache.path}/photo-exports').create();
    await _removeOldCopies(root, trace);
    final folder = batch = await root.createTemp('batch-');
    final copies = await compute(_copyPages, (
      directory: folder.path,
      paths: paths,
      pages: pages,
      name: name,
    ));

    if (share) {
      final result = await SharePlus.instance.share(
        ShareParams(
          files: copies.map((path) => XFile(path)).toList(),
          sharePositionOrigin: shareOrigin,
        ),
      );
      // The chosen macOS share service may read the files after the picker closes.
      keepCopies = result.status != ShareResultStatus.dismissed;
      if (result.status == ShareResultStatus.unavailable) {
        trace?.warn(stage, DiagnosticFailure.unavailable);
      }
      return switch (result.status) {
        ShareResultStatus.success => '사진 ${copies.length}장을 공유 앱에 전달했습니다.',
        ShareResultStatus.dismissed => '공유를 취소했습니다.',
        ShareResultStatus.unavailable => '공유 결과를 확인할 수 없습니다.',
      };
    }

    final album = defaultTargetPlatform == TargetPlatform.android
        ? 'Wordmark'
        : null;
    if (!await Gal.requestPermission(toAlbum: album != null)) {
      trace?.fail(stage, DiagnosticFailure.permissionDenied);
      return '사진 저장 실패. $_permissionDenied';
    }
    for (final path in copies) {
      await Gal.putImage(path, album: album);
      saved++;
    }
    return '사진 $saved장을 갤러리에 저장했습니다.';
  } on _PhotoExportException catch (error) {
    trace?.fail(stage, error.failure);
    return error.message;
  } on FormatException catch (error) {
    trace?.fail(stage, DiagnosticFailure.invalidImage);
    return error.message;
  } on GalException catch (error) {
    trace?.fail(stage, switch (error.type) {
      GalExceptionType.permissionDenied => DiagnosticFailure.permissionDenied,
      GalExceptionType.notEnoughSpace => DiagnosticFailure.storage,
      GalExceptionType.notSupportedFormat => DiagnosticFailure.invalidImage,
      GalExceptionType.unexpected => DiagnosticFailure.platform,
    });
    final reason = switch (error.type) {
      GalExceptionType.permissionDenied => _permissionDenied,
      GalExceptionType.notEnoughSpace => '기기의 저장 공간이 부족합니다.',
      GalExceptionType.notSupportedFormat => '갤러리에서 지원하지 않는 사진 형식입니다.',
      GalExceptionType.unexpected => '갤러리에 사진을 쓸 수 없습니다.',
    };
    return '${saved > 0 ? '$saved장 저장됨. ' : ''}사진 저장 실패. $reason';
  } on Exception catch (e) {
    trace?.reportError(stage, e);
    return share
        ? '사진 공유에 실패했습니다.'
        : '${saved > 0 ? '$saved장 저장됨. ' : ''}사진 저장에 실패했습니다.';
  } finally {
    if (batch != null && !keepCopies) await _deleteCopies(batch, trace);
  }
}

List<String> _copyPages(
  ({String directory, List<String> paths, List<int> pages, String name}) input,
) {
  final name = safeFolder(input.name, '사진');
  final copies = <String>[];
  for (final page in input.pages) {
    final bytes = _readPage(input.paths[page], page + 1);
    final extension = _photoExtension(bytes, page + 1);
    final path = '${input.directory}/${name}_${page + 1}.$extension';
    File(path).writeAsBytesSync(bytes);
    copies.add(path);
  }
  return copies;
}

Uint8List _readPage(String path, int page) {
  try {
    return File(path).readAsBytesSync();
  } on FileSystemException {
    throw _PhotoExportException(
      DiagnosticFailure.storage,
      '$page페이지 사진 파일이 삭제되었거나 읽을 수 없습니다.',
    );
  }
}

String _photoExtension(Uint8List bytes, int page) {
  try {
    final decoder = img.findDecoderForData(bytes);
    if (decoder != null && decoder.decode(bytes) != null) {
      return decoder.format.name;
    }
  } catch (_) {
    // Some decoders throw when a file has a valid header and damaged data.
  }
  throw FormatException('$page페이지 사진 파일이 손상되었거나 지원하지 않는 형식입니다.');
}

Future<void> _removeOldCopies(Directory root, DiagnosticTrace? trace) async {
  final cutoff = DateTime.now().subtract(const Duration(days: 1));
  await for (final entry in root.list(followLinks: false)) {
    if (entry is Directory && (await entry.stat()).modified.isBefore(cutoff)) {
      await _deleteCopies(entry, trace);
    }
  }
}

Future<void> _deleteCopies(Directory folder, DiagnosticTrace? trace) async {
  try {
    await folder.delete(recursive: true);
  } on FileSystemException {
    trace?.warn(DiagnosticStage.cleanPhotoExports, DiagnosticFailure.storage);
    // The OS can reclaim cached copies if cleanup fails.
  }
}

class _PhotoExportException implements Exception {
  final DiagnosticFailure failure;
  final String message;
  const _PhotoExportException(this.failure, this.message);
}
