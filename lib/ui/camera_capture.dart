import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'widgets.dart' show photoPreviewError;
import 'workspace_theme.dart';

Future<bool> askForNextPhoto(
  BuildContext context, {
  required Uint8List photo,
  required int count,
  required int maxPhotos,
}) async =>
    await showDialog<bool>(
      context: context,
      animationStyle: WorkspaceMotion.dialog(context),
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('사진 $count장 추가됨'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 320,
              height: 220,
              child: Image.memory(
                photo,
                fit: BoxFit.contain,
                errorBuilder: (_, error, _) => photoPreviewError(
                  error,
                  const Center(child: Text('사진을 열 수 없습니다.')),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text('$count / $maxPhotos장'),
          ],
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('촬영 완료'),
          ),
          if (count < maxPhotos)
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, true),
              icon: const Icon(Icons.camera_alt_outlined),
              label: const Text('한 장 더 촬영'),
            ),
        ],
      ),
    ) ==
    true;
