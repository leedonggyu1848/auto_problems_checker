import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

const gradingJson =
    '{"ok":[1],"wrong":[{"index":2,"verdict":"X","read":"bok","reason":"철자 오류","wrong":["bok"]}]}';

class Adapter implements HttpClientAdapter {
  RequestOptions? request;
  int status = 200;
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    request = options;
    final j = switch (options.uri.host) {
      'generativelanguage.googleapis.com' => {
        'candidates': [
          {
            'content': {
              'parts': [
                {'text': gradingJson},
              ],
            },
          },
        ],
      },
      'api.openai.com' => {
        'choices': [
          {
            'message': {'content': gradingJson},
          },
        ],
      },
      _ => {
        'content': [
          {'type': 'text', 'text': gradingJson},
        ],
      },
    };
    return ResponseBody.fromString(
      jsonEncode(j),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }
}

class CatalogAdapter implements HttpClientAdapter {
  final List<Map<String, dynamic>> pages;
  final requests = <RequestOptions>[];
  int status = 200;
  CatalogAdapter(this.pages);
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      jsonEncode(pages[requests.length - 1]),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }
}
