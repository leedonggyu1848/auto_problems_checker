import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wordmark/data/drive_photos.dart';

class _AuthorizedDrive extends DrivePhotos {
  _AuthorizedDrive(Dio dio) : super(dio: dio);
  @override
  Future<Options> authorizedOptions() async =>
      Options(headers: {'Authorization': 'Bearer test'});
}

void main() {
  test('Drive upload addresses each folder, sends image bytes and checks the server MD5', () async {
    final dio = Dio(
      BaseOptions(baseUrl: 'https://www.googleapis.com/drive/v3/'),
    );
    final names = <String>[];
    var uploadedHash = 'incorrect';
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (r, h) async {
          Object? data;
          final headers = Headers();
          if (r.method == 'GET') {
            data = {'files': []};
          } else if (r.method == 'PUT') {
            final bytes = await (r.data as Stream<List<int>>)
                .expand((v) => v)
                .toList();
            expect(bytes, [1, 2, 3]);
            data = {'id': 'saved-page', 'md5Checksum': uploadedHash};
          } else if (r.queryParameters['uploadType'] == 'resumable') {
            expect(r.data['name'], 'p1.jpg');
            expect(r.data['parents'], ['folder-5']);
            headers.set(
              'location',
              'https://www.googleapis.com/upload/drive/v3/files?upload_id=test',
            );
          } else {
            names.add(r.data['name'] as String);
            data = {'id': 'folder-${names.length}'};
          }
          h.resolve(
            Response(
              requestOptions: r,
              data: data,
              headers: headers,
              statusCode: 200,
            ),
          );
        },
      ),
    );
    final drive = _AuthorizedDrive(dio);
    Future<String> upload() => drive.put(
      'answers/exam/student/1/p1.jpg',
      Uint8List.fromList([1, 2, 3]),
      'verified',
    );
    await expectLater(upload(), throwsFormatException);
    expect(names, ['Wordmark', 'answers', 'exam', 'student', '1']);
    uploadedHash = 'verified';
    expect(await upload(), 'saved-page');
  });
}
