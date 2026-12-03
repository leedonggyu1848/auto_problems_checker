import 'dart:io';

import 'package:wordmark/data/draft_store.dart';
import 'package:wordmark/domain/editor_draft.dart';

class MemoryDraftStore extends DraftStore {
  final saved = <String, EditorDraft>{};
  MemoryDraftStore() : super(Directory.systemTemp);
  @override
  Future<void> save(String kind, EditorDraft draft) async =>
      saved[kind] = draft;
  @override
  Future<EditorDraft?> load(String kind) async => saved[kind];
}
