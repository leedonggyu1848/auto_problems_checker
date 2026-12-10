import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../app_controller.dart';
import '../data/diagnostic_log.dart';
import '../data/prompts.dart';
import '../domain/capture_method.dart';
import 'prompt_editor_dialog.dart';
import 'widgets.dart';

class SettingsScreen extends StatefulWidget {
  final AppController controller;
  final VoidCallback onApiSettings;
  final VoidCallback? onUsage;
  const SettingsScreen({
    required this.controller,
    required this.onApiSettings,
    this.onUsage,
    super.key,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final _packageInfo = _loadPackageInfo();
  bool _exporting = false;

  static const _captureLabels = {
    CaptureMethod.documentScanner: 'Google 문서 스캐너',
    CaptureMethod.camera: '일반 카메라',
  };

  Future<PackageInfo> _loadPackageInfo() async {
    try {
      return await PackageInfo.fromPlatform();
    } catch (e) {
      widget.controller.diagnosticTrace?.reportError(
        DiagnosticStage.loadPackageInfo,
        e,
      );
      rethrow;
    }
  }

  Future<void> _chooseCaptureMethod() async {
    final method = await showDialog<CaptureMethod>(
      context: context,
      animationStyle: WorkspaceMotion.dialog(context),
      builder: (context) => SimpleDialog(
        title: const Text('기본 촬영 방식'),
        children: [
          for (final entry in _captureLabels.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, entry.key),
              child: Text(entry.value),
            ),
        ],
      ),
    );
    if (method != null && mounted) {
      await widget.controller.setCaptureMethod(method);
    }
  }

  void _editPrompt(PromptKind kind) => showDialog<void>(
    context: context,
    animationStyle: WorkspaceMotion.dialog(context),
    barrierDismissible: false,
    builder: (_) =>
        PromptEditorDialog(controller: widget.controller, kind: kind),
  );

  Future<void> _exportDiagnostics() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    String? message;
    try {
      final bytes = await widget.controller.diagnostics!.snapshot();
      if (bytes.isEmpty) {
        message = '내보낼 진단 로그가 없습니다.';
      } else if (mounted) {
        final saved = await FilePicker.saveFile(
          dialogTitle: '진단 로그 저장',
          fileName: 'wordmark-diagnostics.jsonl',
          mimeType: 'application/x-ndjson',
          bytes: bytes,
        );
        if (saved != null) message = '진단 로그를 저장했습니다.';
      }
    } catch (e) {
      widget.controller.diagnosticTrace?.reportError(
        DiagnosticStage.exportDiagnostics,
        e,
      );
      message = '진단 로그를 내보내지 못했습니다. 저장 공간과 권한을 확인하세요.';
    } finally {
      if (mounted) {
        setState(() => _exporting = false);
        if (message != null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(message)));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const PageHeading('설정'),
      Panel(
        child: Column(
          children: [
            if (defaultTargetPlatform == TargetPlatform.android)
              ListTile(
                title: const Text('기본 촬영 방식'),
                subtitle: Text(
                  _captureLabels[widget.controller.captureMethod]!,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _chooseCaptureMethod,
              ),
            ListTile(
              title: const Text('API 설정'),
              trailing: const Icon(Icons.chevron_right),
              onTap: widget.onApiSettings,
            ),
            // Usage has its own tab where there is no photo archive.
            if (widget.onUsage != null)
              ListTile(
                title: const Text('토큰 사용량'),
                trailing: const Icon(Icons.chevron_right),
                onTap: widget.onUsage,
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '모델 프롬프트',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
            ),
            for (final kind in PromptKind.values)
              ListTile(
                title: Text(kind.label),
                subtitle: Text(
                  widget.controller.promptEdited(kind) ? '수정함' : '기본값',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _editPrompt(kind),
              ),
            if (widget.controller.diagnostics != null)
              ListTile(
                title: const Text('진단 로그 내보내기'),
                trailing: const Icon(Icons.file_download_outlined),
                onTap: _exporting ? null : _exportDiagnostics,
              ),
            ListTile(
              title: const Text('앱 버전'),
              trailing: FutureBuilder<PackageInfo>(
                future: _packageInfo,
                builder: (context, snapshot) {
                  if (snapshot.hasError) return const Text('확인할 수 없음');
                  return Text(snapshot.data?.version ?? '불러오는 중');
                },
              ),
            ),
          ],
        ),
      ),
    ],
  );
}
