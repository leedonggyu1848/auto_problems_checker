import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../domain/editor_draft.dart';

/// Photos are written once; subsequent text edits only replace the manifest.
class DraftStore {
  final Directory root;
  final _paths = Expando<String>();
  var _sequence = 0;
  DraftStore(this.root);

  Directory _directory(String kind) {
    if (kind != 'key' && kind != 'submission') throw ArgumentError.value(kind);
    return Directory('${root.path}/drafts/$kind');
  }

  Future<void> save(String kind, EditorDraft draft) async {
    final dir = _directory(kind);
    await dir.create(recursive: true);
    final used = <String>{};
    Future<String> blob(Uint8List bytes) async {
      var name = _paths[bytes];
      if (name == null || !await File('${dir.path}/$name').exists()) {
        name = '${DateTime.now().microsecondsSinceEpoch}-${_sequence++}.bin';
        await File('${dir.path}/$name').writeAsBytes(bytes, flush: true);
        _paths[bytes] = name;
      }
      used.add(name);
      return name;
    }

    final manifest = {
      'name': draft.name,
      'student': draft.student,
      'answers': draft.answers,
      'sheetId': draft.sheetId,
      'keyName': draft.keyName,
      'submissionId': draft.submissionId,
      'selected': draft.selected,
      'photos': [
        for (final photo in draft.photos)
          {
            'original': await blob(photo.original),
            'prepared': await blob(photo.prepared),
            if (photo.uncropped != null)
              'uncropped': await blob(photo.uncropped!),
            'cropFailed': photo.cropFailed,
            'scanned': photo.scanned,
          },
      ],
    };
    final temp = File('${dir.path}/draft.tmp');
    await temp.writeAsString(jsonEncode(manifest), flush: true);
    await temp.rename('${dir.path}/draft.json');
    await for (final file in dir.list()) {
      final name = file.uri.pathSegments.last;
      if (name.endsWith('.bin') && !used.contains(name)) await file.delete();
    }
  }

  Future<EditorDraft?> load(String kind) async {
    final dir = _directory(kind),
        manifest = File('${_directory(kind).path}/draft.json');
    if (!await manifest.exists()) return null;
    final data = jsonDecode(await manifest.readAsString()) as Map;
    final cache = <String, Uint8List>{};
    Future<Uint8List> blob(String name) async {
      if (!RegExp(r'^\d+-\d+\.bin$').hasMatch(name)) {
        throw const FormatException('임시 사진 경로 오류');
      }
      if (cache[name] case final bytes?) return bytes;
      final bytes = await File('${dir.path}/$name').readAsBytes();
      cache[name] = bytes;
      _paths[bytes] = name;
      return bytes;
    }

    final photos = <DraftPhoto>[
      for (final row in data['photos'] as List)
        DraftPhoto(
          original: await blob(row['original'] as String),
          prepared: await blob(row['prepared'] as String),
          uncropped: row['uncropped'] == null
              ? null
              : await blob(row['uncropped'] as String),
          cropFailed: row['cropFailed'] == true,
          scanned: row['scanned'] == true,
        ),
    ];
    return EditorDraft(
      name: data['name'] as String,
      student: data['student'] as String,
      answers: data['answers'] as String,
      sheetId: data['sheetId'] as String?,
      keyName: data['keyName'] as String?,
      submissionId: data['submissionId'] as String?,
      selected: photos.isEmpty
          ? 0
          : (data['selected'] as int).clamp(0, photos.length - 1),
      photos: photos,
    );
  }
}
