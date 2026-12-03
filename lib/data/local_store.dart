import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:image/image.dart' as img;
import 'package:flutter/foundation.dart';

/// Upright, at most 2048px on the long side, JPEG without EXIF/ICC metadata:
/// the form every photo takes before it is shown for review and sent to an API.
Uint8List _prepare(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw const FormatException('지원하지 않는 사진입니다. JPEG 또는 PNG를 선택하세요.');
  }
  var image = img.bakeOrientation(decoded);
  if (image.width > 2048 || image.height > 2048) {
    image = image.width > image.height
        ? img.copyResize(image, width: 2048)
        : img.copyResize(image, height: 2048);
  }
  // Drop camera EXIF (GPS, device info, thumbnail) and color ICC profiles
  // so they are never uploaded or stored with prepared photos.
  image.exif = img.ExifData();
  image.iccProfile = null;
  return Uint8List.fromList(
    img.encodeJpg(image, quality: 90, chroma: img.JpegChroma.yuv420),
  );
}

Future<Uint8List> prepareImage(Uint8List bytes) => compute(_prepare, bytes);

class LocalStore {
  final Directory root;
  LocalStore(this.root);
  static Future<LocalStore> open() async {
    final dir = await getApplicationSupportDirectory();
    final root = Directory('${dir.path}/wordmark');
    await root.create(recursive: true);
    return LocalStore(root);
  }

  bool recoveredFromBackup = false;

  Future<Map<String, dynamic>> _readState(File file) async =>
      Map<String, dynamic>.from(jsonDecode(await file.readAsString()) as Map);

  Future<Map<String, dynamic>> load() async {
    recoveredFromBackup = false;
    final file = File('${root.path}/state.json');
    if (!await file.exists() &&
        !await File('${root.path}/state.bak').exists()) {
      return {};
    }
    try {
      return await _readState(file);
    } catch (_) {
      return loadBackup();
    }
  }

  /// Preserve the original even if the backup also cannot be read.
  Future<Map<String, dynamic>> loadBackup() async {
    final file = File('${root.path}/state.json');
    if (await file.exists()) {
      await file.copy(
        '${root.path}/state.corrupt-${DateTime.now().microsecondsSinceEpoch}.json',
      );
    }
    final state = await _readState(File('${root.path}/state.bak'));
    recoveredFromBackup = true;
    return state;
  }

  /// Install a recovered snapshot only after the controller parsed it fully.
  Future<void> acceptRecovery() async {
    if (!recoveredFromBackup) return;
    final temporary = await File('${root.path}/state.bak')
        .copy('${root.path}/state.tmp');
    await temporary.rename('${root.path}/state.json');
  }

  Future<void> save(Map<String, dynamic> state) async {
    final temporary = File('${root.path}/state.tmp');
    await temporary.writeAsString(jsonEncode(state), flush: true);
    final current = File('${root.path}/state.json');
    if (await current.exists()) {
      await current.copy('${root.path}/state.bak.tmp');
      await File('${root.path}/state.bak.tmp').rename('${root.path}/state.bak');
    }
    await temporary.rename(current.path);
  }

  /// Saves one submission's pages as `answers/<exam>/<student>/<attempt>/p<n>`,
  /// where attempt counts up from 1 per exam and student.
  Future<({int attempt, List<String> paths})> saveAttemptPages(
    String exam,
    String student,
    List<Uint8List> pages,
  ) => _saveNumbered(
    Directory(
      '${root.path}/answers/${safeFolder(exam, '이름 없는 문제')}/'
      '${safeFolder(student, '이름 없음')}',
    ),
    pages,
  );

  /// Saves an answer key's photos as `keys/<exam>/<version>/p<n>`, where
  /// version counts up from 1 per exam.
  Future<List<String>> saveKeyPages(String exam, List<Uint8List> pages) async =>
      (await _saveNumbered(
        Directory('${root.path}/keys/${safeFolder(exam, '이름 없는 문제')}'),
        pages,
      )).paths;

  Future<({int attempt, List<String> paths})> _saveNumbered(
    Directory parent,
    List<Uint8List> pages,
  ) async {
    await parent.create(recursive: true);
    var last = 0;
    await for (final entry in parent.list()) {
      final n = int.tryParse(entry.uri.pathSegments.lastWhere((s) => s != ''));
      if (entry is Directory && n != null && n > last) last = n;
    }
    final dir = Directory('${parent.path}/${last + 1}');
    await dir.create();
    final paths = <String>[];
    for (var i = 0; i < pages.length; i++) {
      final file = File('${dir.path}/p${i + 1}.${_extension(pages[i])}');
      await file.writeAsBytes(pages[i], flush: true);
      paths.add(file.path);
    }
    return (attempt: last + 1, paths: paths);
  }

  /// Writes edited [pages] into the folder of [old] (the same attempt) under
  /// new names, so files a grading result still points at stay intact.
  Future<List<String>> savePagesBeside(
    List<String> old,
    List<Uint8List> pages,
  ) async {
    final dir = old.isEmpty ? root : File(old.first).parent;
    await dir.create(recursive: true);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    return [
      for (var i = 0; i < pages.length; i++)
        (await File(
          '${dir.path}/p${i + 1}-$stamp.${_extension(pages[i])}',
        ).writeAsBytes(pages[i], flush: true)).path,
    ];
  }

  /// Deletes saved pages and their numbered folders once empty.
  Future<void> deletePages(List<String> paths) async {
    final dirs = <String>{};
    for (final path in paths) {
      final file = File(path);
      dirs.add(file.parent.path);
      if (await file.exists()) await file.delete();
    }
    for (final dirPath in dirs) {
      final dir = Directory(dirPath);
      if (dir.path.startsWith('${root.path}/') &&
          dir.path != root.path &&
          await dir.exists() &&
          await dir.list().isEmpty) {
        await dir.delete();
      }
    }
  }
}

/// Turns a typed name into one safe folder name: path separators and
/// characters invalid on macOS/Android become `_`, and empty or dot-only
/// names use [fallback].
String safeFolder(String name, String fallback) {
  var value = name.replaceAll(RegExp(r'[\x00-\x1f/\\:*?"<>|]'), '_').trim();
  if (value.length > 80) value = value.substring(0, 80).trim();
  return RegExp(r'^[.\s]*$').hasMatch(value) ? fallback : value;
}

String _extension(Uint8List bytes) =>
    bytes.length > 3 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4e &&
        bytes[3] == 0x47
    ? 'png'
    : bytes.length > 1 && bytes[0] == 0xff && bytes[1] == 0xd8
    ? 'jpg'
    : 'image';
