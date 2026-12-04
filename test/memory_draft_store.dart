import 'dart:io';

import 'package:wordmark/data/draft_store.dart';
import 'package:wordmark/domain/editor_draft.dart';

class MemoryDraftStore extends DraftStore {
  final saved = <DraftKind, EditorDraft>{};
  MemoryDraftStore() : super(Directory.systemTemp);
  @override
  Future<void> save(DraftKind kind, EditorDraft draft) async =>
      saved[kind] = draft;
  @override
  Future<EditorDraft?> load(DraftKind kind) async => saved[kind];
}
