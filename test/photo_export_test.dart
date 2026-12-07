import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wordmark/data/photo_export.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  const cacheChannel = MethodChannel('plugins.flutter.io/path_provider');
  const galleryChannel = MethodChannel('gal');
  const shareChannel = MethodChannel('dev.fluttercommunity.plus/share');
  late Directory root;
  late File first;
  late File second;
  late List<Uint8List> sourceBytes;
  late List<({String name, Uint8List bytes})> saved;
  late List<List<String>> shares;
  late bool allowSave;
  late int? failAfterSaves;
  late String shareResult;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('wordmark-export-test-');
    final cache = await Directory('${root.path}/cache').create();
    sourceBytes = [
      img.encodeJpg(img.Image(width: 4, height: 3)),
      img.encodePng(img.Image(width: 5, height: 4)),
    ];
    first = await File('${root.path}/p1.jpg').writeAsBytes(sourceBytes[0]);
    second = await File('${root.path}/p2.png').writeAsBytes(sourceBytes[1]);
    saved = [];
    shares = [];
    allowSave = true;
    failAfterSaves = null;
    shareResult = 'example.share.target';
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    messenger.setMockMethodCallHandler(
      cacheChannel,
      (call) async => cache.path,
    );
    messenger.setMockMethodCallHandler(galleryChannel, (call) async {
      if (call.method == 'requestPermission') {
        expect(call.arguments['toAlbum'], isTrue);
        return allowSave;
      }
      expect(call.method, 'putImage');
      expect(call.arguments['album'], 'Wordmark');
      if (saved.length == failAfterSaves) {
        throw PlatformException(code: 'NOT_ENOUGH_SPACE');
      }
      final file = File(call.arguments['path'] as String);
      saved.add((
        name: file.uri.pathSegments.last,
        bytes: file.readAsBytesSync(),
      ));
      return null;
    });
    messenger.setMockMethodCallHandler(shareChannel, (call) async {
      expect(call.method, 'share');
      shares.add(List<String>.from(call.arguments['paths'] as List));
      return shareResult;
    });
  });

  tearDown(() async {
    for (final channel in [cacheChannel, galleryChannel, shareChannel]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
    debugDefaultTargetPlatformOverride = null;
    await root.delete(recursive: true);
  });

  Future<String> export({required bool share, int? page}) => exportPhotos(
    paths: [first.path, second.path],
    name: '3단원/답안지',
    page: page,
    share: share,
    shareOrigin: const Rect.fromLTWH(10, 10, 20, 20),
  );

  test('saves the selected page with its original number and bytes', () async {
    expect(await export(share: false, page: 1), '사진 1장을 갤러리에 저장했습니다.');
    expect(saved.single.name, '3단원_답안지_2.png');
    expect(saved.single.bytes, sourceBytes[1]);
  });

  test('saves all pages in order and leaves the originals readable', () async {
    expect(await export(share: false), '사진 2장을 갤러리에 저장했습니다.');
    expect(saved.map((file) => file.name), ['3단원_답안지_1.jpg', '3단원_답안지_2.png']);
    expect(saved.map((file) => file.bytes), sourceBytes);
    expect(await first.readAsBytes(), sourceBytes[0]);
    expect(await second.readAsBytes(), sourceBytes[1]);
  });

  test('shares both named copies in a single system share request', () async {
    expect(await export(share: true), '사진 2장을 공유 앱에 전달했습니다.');
    final files = shares.single.map(File.new).toList();
    expect(files.map((file) => file.uri.pathSegments.last), [
      '3단원_답안지_1.jpg',
      '3단원_답안지_2.png',
    ]);
    expect(files.map((file) => file.readAsBytesSync()), sourceBytes);
    expect(await first.readAsBytes(), sourceBytes[0]);
    expect(await second.readAsBytes(), sourceBytes[1]);
  });

  test('shares only the selected page and reports a dismissed sheet', () async {
    shareResult = '';
    expect(await export(share: true, page: 1), '공유를 취소했습니다.');
    expect(File(shares.single.single).uri.pathSegments.last, '3단원_답안지_2.png');
  });

  test('reports denied permissions before writing to the gallery', () async {
    allowSave = false;
    expect(await export(share: false), contains('저장 권한이 거부되었습니다'));
    expect(saved, isEmpty);
  });

  test('reports the saved count and reason after a partial save', () async {
    failAfterSaves = 1;
    expect(await export(share: false), '1장 저장됨. 사진 저장 실패. 기기의 저장 공간이 부족합니다.');
    expect(saved.single.name, '3단원_답안지_1.jpg');
  });

  test('rejects missing or corrupt pages before exporting any page', () async {
    await second.delete();
    expect(await export(share: false), contains('2페이지 사진 파일이 삭제되었거나'));
    expect(saved, isEmpty);

    await second.writeAsBytes([0x89, 0x50, 0x4e, 0x47]);
    expect(await export(share: true), contains('2페이지 사진 파일이 손상되었거나'));
    expect(shares, isEmpty);
  });
}
