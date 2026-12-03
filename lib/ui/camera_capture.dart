import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

Future<bool> askForNextPhoto(
  BuildContext context, {
  required Uint8List photo,
  required int count,
  required int maxPhotos,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('사진 $count장 추가됨'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 320,
              height: 220,
              child: Image.memory(photo, fit: BoxFit.contain),
            ),
            const SizedBox(height: 12),
            Text(
              count >= maxPhotos
                  ? '최대 $maxPhotos장까지 추가했습니다. 촬영을 마치고 저장하세요.'
                  : '최대 $maxPhotos장까지 한 장씩 추가할 수 있습니다. 촬영을 마친 뒤 저장하세요.',
            ),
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
