import 'diagnostic_log.dart';
import 'draft_store.dart';
import '../domain/editor_draft.dart';

class DraftQueue {
  final DraftStore draftStore;
  final void Function() onChanged;
  final DiagnosticTrace? diagnostics;
  DraftQueue(this.draftStore, this.onChanged, {this.diagnostics});
  final drafts = <DraftKind, EditorDraft>{};
  final _pending = <DraftKind, EditorDraft>{};
  Future<void>? _saving;
  String? error;
  final failed = <DraftKind>{};
  DraftKind? _writing;

  /// Whether the latest [update] for [kind] has been written to the store.
  bool isSaved(DraftKind kind) =>
      !_pending.containsKey(kind) && _writing != kind && !failed.contains(kind);

  /// What the screens show: the error and which kinds are saved.
  String _status() =>
      '$error|${[for (final k in DraftKind.values) isSaved(k)].join(',')}';

  void update(DraftKind kind, EditorDraft draft) {
    drafts[kind] = draft;
    _pending[kind] = draft;
    _saving ??= _drainDrafts();
  }

  Future<void> _drainDrafts() async {
    // Start after updateDraft has assigned _saving, even for in-memory stores.
    await Future<void>.value();
    try {
      while (_pending.isNotEmpty) {
        final kind = _pending.keys.first;
        final before = _status();
        final draft = _pending.remove(kind)!;
        _writing = kind;
        try {
          await draftStore.save(kind, draft);
          failed.remove(kind);
          if (failed.isEmpty) error = null;
        } catch (e) {
          (diagnostics ?? DiagnosticTrace.current)?.reportError(
            DiagnosticStage.saveDraft,
            e,
            fallback: DiagnosticFailure.storage,
          );
          failed.add(kind);
          error = '임시 저장에 실패했습니다. 앱을 닫기 전에 사진과 입력 내용을 저장하세요.';
        } finally {
          _writing = null;
        }
        // Notify only when the shown status changes; a newer pending write of
        // the same kind keeps it at 저장 중.
        if (_status() != before) onChanged();
      }
    } finally {
      _saving = null;
    }
  }

  Future<void> flush() async {
    while (_saving != null) {
      await _saving;
    }
  }
}
