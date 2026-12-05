import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../app_controller.dart';
import '../domain/capture_method.dart';
import 'widgets.dart';

class SettingsScreen extends StatefulWidget {
  final AppController controller;
  final VoidCallback onApiSettings;
  const SettingsScreen({
    required this.controller,
    required this.onApiSettings,
    super.key,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final _packageInfo = PackageInfo.fromPlatform();

  static const _captureLabels = {
    CaptureMethod.documentScanner: 'Google 문서 스캐너',
    CaptureMethod.camera: '일반 카메라',
  };

  Future<void> _chooseCaptureMethod() async {
    final method = await showDialog<CaptureMethod>(
      context: context,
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
