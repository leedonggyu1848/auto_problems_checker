import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'widgets.dart';

import '../app_controller.dart';
import '../data/diagnostic_log.dart';
import '../data/document_scanner.dart';
import '../data/key_photo_picker.dart';
import '../data/local_store.dart';
import '../domain/capture_method.dart';
import '../domain/document_crop.dart';
import '../domain/editor_draft.dart';
import '../domain/photo_editor_controller.dart';
import 'camera_capture.dart';
import 'crop_dialog.dart';

mixin PhotoEditor<T extends StatefulWidget> on State<T> {
  AppController get editorApp;
  DocumentPhotoScanner? get editorScanner;
  KeyPhotoPicker? get editorPicker;
  int get photoLimit;
  bool get keyEditor;
  void change(VoidCallback action);
  final photoEditor = PhotoEditorController(prepare: prepareImage);
  List<DraftPhoto> get pages => photoEditor.photos;
  int get shown => photoEditor.selected;
  set shown(int value) => photoEditor.selected = value;

  @override
  void dispose() {
    photoEditor.dispose();
    super.dispose();
  }

  final cropFailed = Expando<bool>();
  final scanned = Expando<bool>();

  void restoreDraftPhotos(EditorDraft draft) {
    pages
      ..clear()
      ..addAll(draft.photos);
    for (final photo in pages) {
      cropFailed[photo.original] = photo.cropFailed;
      scanned[photo.original] = photo.scanned;
    }
    shown = pages.isEmpty ? 0 : draft.selected.clamp(0, pages.length - 1);
  }

  ({List<DraftPhoto> photos, int selected}) snapshotDraftPhotos() => (
    photos: [
      for (final photo in pages)
        DraftPhoto(
          original: photo.original,
          prepared: photo.prepared,
          uncropped: photo.uncropped,
          cropFailed: cropFailed[photo.original] == true,
          scanned: scanned[photo.original] == true,
        ),
    ],
    selected: shown,
  );

  Future<void> pick(bool camera) async {
    if (camera &&
        editorApp.captureMethod == CaptureMethod.documentScanner &&
        (Platform.isAndroid || editorScanner != null)) {
      final remaining = photoLimit - pages.length;
      if (remaining <= 0) return;
      List<Uint8List>? images;
      final trace = editorApp.diagnosticTrace;
      Future<List<Uint8List>> scan() =>
          (editorScanner ?? DocumentPhotoScanner()).scan(pageLimit: remaining);
      try {
        images = await (trace == null ? scan() : trace.run(scan));
      } on Exception catch (e) {
        trace?.warn(
          DiagnosticStage.scanDocument,
          DiagnosticFailure.fromError(e),
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('문서 스캐너를 열 수 없어 일반 카메라로 전환합니다.')),
        );
        await WidgetsBinding.instance.endOfFrame;
      }
      if (!mounted) return;
      if (images != null) {
        final incoming = images;
        if (incoming.isEmpty) return;
        await editorApp.run('스캔 사진 준비 중', () async {
          if (incoming.length > remaining) {
            throw const FormatException('사진 장수를 초과했습니다.');
          }
          final prepared = [
            for (final p in incoming)
              DraftPhoto(original: p, prepared: await prepareImage(p)),
          ];
          if (keyEditor) {
            validateKeyPhotos([
              ...pages.map((p) => p.prepared),
              ...prepared.map((p) => p.prepared),
            ]);
          }
          if (!mounted) return;
          change(() {
            shown = pages.length;
            for (final p in prepared) {
              scanned[p.original] = true;
              pages.add(p);
            }
          });
        }, stage: DiagnosticStage.preparePhotos);
        return;
      }
    }
    final added = await editorApp.run(
      keyEditor ? '정답지 사진 준비 중' : '답안 사진 준비 중',
      () async {
        final originals = <Uint8List>[];
        originals.addAll(
          await (editorPicker ?? KeyPhotoPicker(prepare: keyEditor)).pick(
            camera: camera,
          ),
        );
        if (pages.length + originals.length > photoLimit) {
          throw FormatException(
            keyEditor
                ? '정답지 사진은 최대 $photoLimit장 선택하세요.'
                : '학생당 최대 $photoLimit장까지 저장할 수 있습니다.',
          );
        }
        final added = [
          for (final original in originals)
            DraftPhoto(
              original: original,
              prepared: keyEditor ? original : await prepareImage(original),
              uncropped: null,
            ),
        ];
        if (keyEditor) {
          validateKeyPhotos([
            ...pages.map((p) => p.prepared),
            ...added.map((p) => p.prepared),
          ]);
        }
        return added;
      },
      stage: DiagnosticStage.pickPhotos,
    );
    if (added != null && added.isNotEmpty && mounted) {
      change(() {
        shown = pages.length;
        pages.addAll(added);
      });
      if (camera &&
          await askForNextPhoto(
            context,
            photo: pages[shown].prepared,
            count: pages.length,
            maxPhotos: photoLimit,
          ) &&
          mounted) {
        await pick(true);
      }
    }
  }

  Widget cropActions() => PaperCropBar(
    cropped: pages[shown].uncropped != null,
    onManual: () => cropManually(shown),
    onUndo: () => undoCrop(shown),
    onAutoAll: pages.any(_canAutoCrop) ? cropAll : null,
    onUndoAll: pages.length > 1 && pages.any((p) => p.uncropped != null)
        ? undoAllCrops
        : null,
  );

  bool _canAutoCrop(DraftPhoto page) =>
      page.uncropped == null && scanned[page.original] != true;

  /// Cuts the paper out of page [index], keeping the uncut photo for undo.
  Future<void> cropManually(int index) async {
    final page = pages[index];
    final cut = await cropToPaper(
      context,
      editorApp,
      source: page.original,
      preview: page.prepared,
    );
    if (cut == null || !mounted) return;
    final prepared = await editorApp.run(
      '사진 준비 중',
      () => prepareImage(cut),
      stage: DiagnosticStage.preparePhotos,
    );
    if (prepared == null || !mounted || pages[index] != page) return;
    cropFailed[page.original] = false;
    scanned[cut] = scanned[page.original];
    change(
      () => pages[index] = DraftPhoto(
        original: cut,
        prepared: prepared,
        uncropped: page.uncropped ?? page.original,
      ),
    );
  }

  Future<void> undoCrop(int index) async {
    final page = pages[index], uncut = page.uncropped;
    if (uncut == null) return;
    scanned[uncut] = scanned[page.original];
    final prepared = await editorApp.run(
      '사진 준비 중',
      () async => (await photoEditor.restore(page)).prepared,
      stage: DiagnosticStage.preparePhotos,
    );
    if (prepared == null || !mounted || pages[index] != page) return;
    change(
      () => pages[index] = DraftPhoto(
        original: uncut,
        prepared: prepared,
        uncropped: null,
      ),
    );
  }

  /// Automatically crops every page that has not been cropped yet, keeping
  /// each uncut original so individual or all crops can be undone before saving.
  Future<void> cropAll() async {
    final snapshot = List.of(pages);
    final targets = [
      for (var i = 0; i < snapshot.length; i++)
        if (_canAutoCrop(snapshot[i])) i,
    ];
    if (targets.isEmpty) return;
    final result = await editorApp.run('전체 자동 자르기 중', () async {
      final trace = editorApp.diagnosticTrace;
      final cropped = <int, DraftPhoto>{};
      final failed = <int>[];
      for (final i in targets) {
        final page = snapshot[i];
        var stage = DiagnosticStage.detectPaper;
        try {
          final corners = await detectPaper(page.original);
          if (corners == null) {
            trace?.warn(stage, DiagnosticFailure.paperNotFound);
            failed.add(i);
            continue;
          }
          stage = DiagnosticStage.cropPhoto;
          final cut = await cropPaper(page.original, corners);
          stage = DiagnosticStage.preparePhotos;
          final prepared = await prepareImage(cut);
          cropped[i] = DraftPhoto(original: cut, prepared: prepared);
        } on Exception catch (e) {
          trace?.reportError(
            stage,
            e,
            fallback: DiagnosticFailure.invalidImage,
          );
          failed.add(i);
        }
      }
      return (cropped: cropped, failed: failed);
    }, stage: DiagnosticStage.cropPhoto);
    if (result == null || !mounted) return;
    change(() {
      for (final i in targets) {
        cropFailed[snapshot[i].original] = result.failed.contains(i);
      }
      for (final entry in result.cropped.entries) {
        final i = entry.key;
        if (i < pages.length && pages[i] == snapshot[i]) {
          scanned[entry.value.original] = scanned[snapshot[i].original];
          pages[i] = DraftPhoto(
            original: entry.value.original,
            prepared: entry.value.prepared,
            uncropped: snapshot[i].original,
          );
        }
      }
    });
    final ok = result.cropped.length, fail = result.failed.length;
    final message = ok == 0
        ? '자동 인식 실패 · 직접 자르기를 사용하세요'
        : fail == 0
        ? '$ok장 자동 자르기 완료'
        : '$ok장 완료 · $fail장 자동 인식 실패';
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// Restores every cropped page back to its uncut original before saving.
  Future<void> undoAllCrops() async {
    final snapshot = List.of(pages);
    final targets = [
      for (var i = 0; i < snapshot.length; i++)
        if (snapshot[i].uncropped != null) i,
    ];
    if (targets.isEmpty) return;
    final restored = await editorApp.run('원래대로 되돌리는 중', () async {
      final map = <int, DraftPhoto>{};
      for (final i in targets) {
        map[i] = await photoEditor.restore(snapshot[i]);
      }
      return map;
    }, stage: DiagnosticStage.preparePhotos);
    if (restored == null || !mounted) return;
    change(() {
      for (final entry in restored.entries) {
        final i = entry.key;
        if (i < pages.length && pages[i] == snapshot[i]) {
          scanned[entry.value.original] = scanned[snapshot[i].original];
          pages[i] = DraftPhoto(
            original: entry.value.original,
            prepared: entry.value.prepared,
            uncropped: null,
          );
        }
      }
    });
  }

  Widget pageEditor() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _pageSelector(),
      if (pages.any((p) => cropFailed[p.original] == true))
        _cropFailureNotice(),
      const SizedBox(height: 12),
      SizedBox(
        height: 240,
        child: InteractiveViewer(
          key: ValueKey(pages[shown]),
          maxScale: 5,
          child: Image.memory(
            pages[shown].prepared,
            errorBuilder: (_, error, _) => photoPreviewError(
              error,
              const Center(child: Text('사진을 열 수 없습니다.')),
              trace: editorApp.diagnosticTrace,
            ),
          ),
        ),
      ),
      _pageActions(),
      cropActions(),
    ],
  );
  Widget _pageActions() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      TextButton.icon(
        onPressed: shown > 0 ? () => movePage(shown, -1) : null,
        icon: const Icon(Icons.move_up),
        label: const Text('앞으로 옮기기'),
      ),
      TextButton.icon(
        onPressed: shown < pages.length - 1 ? () => movePage(shown, 1) : null,
        icon: const Icon(Icons.move_down),
        label: const Text('뒤로 옮기기'),
      ),
      TextButton.icon(
        onPressed: () => removePage(shown),
        icon: const Icon(Icons.delete_outline),
        label: Text('${shown + 1}페이지 삭제'),
      ),
    ],
  );

  Widget _pageSelector() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (var i = 0; i < pages.length; i++)
        DragTarget<DraftPhoto>(
          key: ObjectKey(pages[i]),
          onWillAcceptWithDetails: (drag) =>
              pages.contains(drag.data) && pages[i] != drag.data,
          onAcceptWithDetails: (drag) {
            final source = pages.indexOf(drag.data);
            if (source >= 0) movePage(source, i - source);
          },
          builder: (context, candidates, _) => LongPressDraggable<DraftPhoto>(
            data: pages[i],
            feedback: Material(
              color: Colors.transparent,
              child: Chip(label: Text('${i + 1}페이지')),
            ),
            childWhenDragging: Opacity(
              opacity: .4,
              child: Chip(label: Text('${i + 1}페이지')),
            ),
            child: ChoiceChip(
              side: candidates.isEmpty
                  ? null
                  : const BorderSide(color: green, width: 2),
              avatar: cropFailed[pages[i].original] == true
                  ? const Icon(
                      Icons.warning_amber_rounded,
                      color: reviewColor,
                      size: 18,
                    )
                  : null,
              label: Text('${i + 1}페이지'),
              selected: shown == i,
              onSelected: (_) => change(() => shown = i),
            ),
          ),
        ),
    ],
  );

  Widget _cropFailureNotice() => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(top: 12),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: reviewBannerFill,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '자동 자르기 실패',
          style: TextStyle(color: reviewColor, fontWeight: FontWeight.bold),
        ),
        const Text('페이지를 선택해 사진을 확인하고 직접 자르기를 사용하세요.'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var i = 0; i < pages.length; i++)
              if (cropFailed[pages[i].original] == true)
                ActionChip(
                  avatar: const Icon(
                    Icons.warning_amber_rounded,
                    size: 18,
                    color: reviewColor,
                  ),
                  label: Text('${i + 1}페이지 확인'),
                  onPressed: () => change(() => shown = i),
                ),
          ],
        ),
      ],
    ),
  );
  void removePage(int index) => change(() => photoEditor.remove(index));
  void movePage(int index, int offset) =>
      change(() => photoEditor.move(index, offset));
}
