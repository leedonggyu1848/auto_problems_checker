import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:image/image.dart' as img;
import 'package:flutter/foundation.dart';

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
  return Uint8List.fromList(img.encodeJpg(image, quality: 90));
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

  Future<Map<String, dynamic>> load() async {
    final file = File('${root.path}/state.json');
    if (!await file.exists()) return {};
    return Map<String, dynamic>.from(
      jsonDecode(await file.readAsString()) as Map,
    );
  }

  Future<void> save(Map<String, dynamic> state) async {
    final temporary = File('${root.path}/state.tmp');
    await temporary.writeAsString(jsonEncode(state), flush: true);
    await temporary.rename('${root.path}/state.json');
  }

  Future<String> saveImage(Uint8List bytes, String id) async {
    final file = File('${root.path}/$id.image');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }
}
