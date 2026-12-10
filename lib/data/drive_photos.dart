import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:image/image.dart' as img;

import 'drive_config.dart';

const _scope = ['https://www.googleapis.com/auth/drive.file'];

class DrivePhotos {
  DrivePhotos({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: 'https://www.googleapis.com/drive/v3/',
              connectTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(minutes: 2),
              sendTimeout: const Duration(minutes: 2),
            ),
          );
  final Dio _dio;
  final _folders = <String, String>{};
  GoogleSignInAccount? account;
  String? get accountId => account?.id;
  String? get accountEmail => account?.email;
  Future<void>? _initialization;

  /// Overridable so tests can stand in for a configured platform.
  String get clientId => driveClientId;
  bool get available => clientId.isNotEmpty;

  Future<void> initialize() async {
    if (!available) return;
    try {
      await (_initialization ??= _initialize());
    } catch (_) {
      _initialization = null;
      rethrow;
    }
  }

  Future<void> _initialize() async {
    final google = GoogleSignIn.instance;
    await google.initialize(
      clientId: Platform.isMacOS ? clientId : null,
      serverClientId: Platform.isAndroid ? clientId : null,
    );
    account = await google.attemptLightweightAuthentication();
  }

  /// Opens Google's own sign-in so the user picks an account and allows
  /// Drive access. False when they close it without signing in.
  Future<bool> connect() async {
    if (!available) {
      throw const FormatException('이 기기에서는 Google Drive 로그인을 지원하지 않습니다.');
    }
    await initialize();
    try {
      final user = await GoogleSignIn.instance.authenticate(scopeHint: _scope);
      await user.authorizationClient.authorizeScopes(_scope);
      _folders.clear();
      account = user;
      return true;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return false;
      throw FormatException('Google 로그인에 실패했습니다. (${e.code.name})');
    }
  }

  Future<void> disconnect() async {
    await GoogleSignIn.instance.signOut();
    account = null;
    _folders.clear();
  }

  Future<Options> authorizedOptions() async {
    final headers = await account?.authorizationClient.authorizationHeaders(
      _scope,
    );
    if (headers == null) {
      throw const FormatException('사진 보관에서 Google Drive를 다시 연결하세요.');
    }
    return Options(headers: headers);
  }

  String _quoted(String name) =>
      name.replaceAll(r'\', r'\\').replaceAll("'", r"\'");

  Future<List<dynamic>> _find(
    String parent,
    String name, {
    required bool folder,
  }) async {
    final op = folder ? '=' : '!=';
    final response = await _dio.get(
      'files',
      options: await authorizedOptions(),
      queryParameters: {
        'q':
            "'${_quoted(parent)}' in parents and trashed = false and name = '${_quoted(name)}' and mimeType $op 'application/vnd.google-apps.folder'",
        'fields': 'files(id,md5Checksum)',
      },
    );
    return response.data['files'] as List;
  }

  Future<String> put(String path, Uint8List bytes, String checksum) async {
    var parent = 'root';
    final parts = ['Wordmark', ...path.split('/')];
    for (final name in parts.take(parts.length - 1)) {
      final cacheKey = '$parent/$name';
      var id = _folders[cacheKey];
      if (id == null) {
        final matches = await _find(parent, name, folder: true);
        id = matches.isNotEmpty
            ? matches.first['id'] as String
            : (await _dio.post(
                    'files',
                    options: await authorizedOptions(),
                    data: {
                      'name': name,
                      'parents': [parent],
                      'mimeType': 'application/vnd.google-apps.folder',
                    },
                  )).data['id']
                  as String;
        _folders[cacheKey] = id;
      }
      parent = id;
    }
    final matches = await _find(parent, parts.last, folder: false);
    for (final match in matches) {
      if (match['md5Checksum'] == checksum) return match['id'] as String;
    }
    final start = await _dio.post(
      'https://www.googleapis.com/upload/drive/v3/files',
      queryParameters: {'uploadType': 'resumable', 'fields': 'id,md5Checksum'},
      options: await authorizedOptions(),
      data: {
        'name': parts.last,
        'parents': [parent],
        'mimeType': path.endsWith('.png') ? 'image/png' : 'image/jpeg',
      },
    );
    final session = Uri.parse(start.headers.value('location')!);
    if (session.scheme != 'https' || session.host != 'www.googleapis.com') {
      throw const FormatException('Drive 업로드 주소를 확인할 수 없습니다.');
    }
    final uploaded = await _dio.putUri(
      session,
      data: Stream.value(bytes),
      options: Options(headers: {Headers.contentLengthHeader: bytes.length}),
    );
    if (uploaded.data['md5Checksum'] != checksum) {
      throw const FormatException('Drive 사진의 무결성 확인에 실패했습니다.');
    }
    return uploaded.data['id'] as String;
  }

  Future<List<int>> get(String id) async {
    final options = await authorizedOptions();
    options.responseType = ResponseType.bytes;
    return (await _dio.get<List<int>>(
      'files/${Uri.encodeComponent(id)}',
      queryParameters: {'alt': 'media'},
      options: options,
    )).data!;
  }
}

class PhotoArchive {
  PhotoArchive(this.root, this.drive);
  final Directory root;
  final DrivePhotos drive;
  final _index = <String, dynamic>{};
  bool _loaded = false;
  bool transferring = false;
  File get _file => File('${root.path}/sync_index.json');

  void load() {
    if (_loaded) return;
    if (_file.existsSync()) {
      _index.addAll(
        jsonDecode(_file.readAsStringSync()) as Map<String, dynamic>,
      );
    }
    _loaded = true;
  }

  String? relative(String path) {
    final prefix = '${root.path}/';
    if (!path.startsWith(prefix)) return null;
    final rel = path.substring(prefix.length);
    final parts = rel.split('/');
    if (parts.any((p) => p.isEmpty || p == '.' || p == '..')) return null;
    if (!(parts.first == 'answers' && parts.length == 5 ||
        parts.first == 'keys' && parts.length == 4)) {
      return null;
    }
    return RegExp(r'^p\d+(?:-\d+)?\.(jpg|png)$').hasMatch(parts.last)
        ? rel
        : null;
  }

  String currentPath(String saved) {
    if (saved.startsWith('${root.path}/')) return saved;
    const marker = '/wordmark/';
    final offset = saved.lastIndexOf(marker);
    if (offset < 0) return saved;
    final rel = saved.substring(offset + marker.length);
    final path = '${root.path}/$rel';
    return relative(path) != null &&
            (_index.containsKey(rel) || File(path).existsSync())
        ? path
        : saved;
  }

  /// A small copy kept on the device when the photo goes to Drive, so the
  /// archive can still show which sheet it is.
  File? thumbnail(String path) {
    final rel = relative(path);
    return rel == null ? null : File('${root.path}/thumbs/$rel');
  }

  bool stored(String path) =>
      _index.containsKey(relative(path)) && !File(path).existsSync();
  int remoteSize(String path) => _index[relative(path)]?['size'] as int? ?? 0;
  int get count => _index.length;

  /// The Google account id the photo was archived under.
  String? owner(String path) => _index[relative(path)]?['account'] as String?;

  /// That account's email, when it was recorded at upload.
  String? ownerEmail(String path) =>
      _index[relative(path)]?['email'] as String?;

  /// Archived under the account connected now, so it can come back.
  bool downloadable(String path) =>
      stored(path) && drive.accountId != null && owner(path) == drive.accountId;

  Future<void> _writes = Future.value();

  Future<void> _updateIndex(void Function(Map<String, dynamic>) update) {
    final write = _writes.then((_) async {
      final next = Map.of(_index);
      update(next);
      final temp = File('${_file.path}.tmp');
      await temp.writeAsString(jsonEncode(next), flush: true);
      await temp.rename(_file.path);
      _index
        ..clear()
        ..addAll(next);
    });
    _writes = write.catchError((Object _) {});
    return write;
  }

  Future<void> forget(Iterable<String> paths) async {
    load();
    final removed = paths.map(relative).whereType<String>().toSet();
    for (final rel in removed) {
      final thumb = File('${root.path}/thumbs/$rel');
      if (await thumb.exists()) await thumb.delete();
    }
    if (removed.any(_index.containsKey)) {
      await _updateIndex(
        (index) => index.removeWhere((key, _) => removed.contains(key)),
      );
    }
  }

  Future<void> move(
    String path, {
    required bool upload,
    required bool Function() eligible,
  }) async {
    if (transferring) throw const FormatException('사진을 전송 중입니다.');
    transferring = true;
    try {
      load();
      final rel = relative(path);
      final user = drive.accountId;
      if (user == null) throw const FormatException('사진 보관에서 Drive를 연결하세요.');
      if (rel == null || !eligible()) {
        throw const FormatException('사진 전송 대상을 다시 확인하세요.');
      }
      final file = File('${root.path}/$rel');
      if (upload) {
        final bytes = await file.readAsBytes();
        final hash = md5.convert(bytes).toString();
        final id = await drive.put(rel, bytes, hash);
        if (!eligible() || drive.accountId != user) {
          throw const FormatException('사진 상태가 변경되어 원본을 유지했습니다.');
        }
        await _updateIndex((index) {
          index[rel] = {
            'id': id,
            'md5': hash,
            'size': bytes.length,
            'account': user,
            'email': ?drive.accountEmail,
          };
        });
        final currentHash = md5.convert(await file.readAsBytes()).toString();
        if (!eligible() || drive.accountId != user || currentHash != hash) {
          throw const FormatException('사진 상태가 변경되어 원본을 유지했습니다.');
        }
        await _keepThumbnail(rel, bytes);
        await file.delete();
      } else {
        if (await file.exists()) return;
        final entry = _index[rel];
        if (entry == null || entry['account'] != user) {
          throw const FormatException('사진을 보관한 Google 계정으로 연결하세요.');
        }
        final bytes = await drive.get(entry['id'] as String);
        if (md5.convert(bytes).toString() != entry['md5']) {
          throw const FormatException('내려받은 사진의 무결성 확인에 실패했습니다.');
        }
        await file.parent.create(recursive: true);
        final temp = File('${file.path}.download');
        await temp.writeAsBytes(bytes, flush: true);
        if (!eligible() || drive.accountId != user || await file.exists()) {
          await temp.delete();
          throw const FormatException('사진 상태가 변경되었습니다.');
        }
        await temp.rename(file.path);
      }
    } finally {
      transferring = false;
    }
  }

  /// Best effort: a photo that cannot be shrunk still moves, it only shows
  /// without a preview.
  Future<void> _keepThumbnail(String rel, Uint8List bytes) async {
    try {
      final small = await compute(_shrink, bytes);
      if (small == null) return;
      final thumb = File('${root.path}/thumbs/$rel');
      await thumb.parent.create(recursive: true);
      await thumb.writeAsBytes(small, flush: true);
    } catch (_) {}
  }
}

Uint8List? _shrink(Uint8List bytes) {
  final image = img.decodeImage(bytes);
  if (image == null) return null;
  return img.encodeJpg(img.copyResize(image, width: 160), quality: 70);
}
