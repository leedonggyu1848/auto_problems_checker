import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:wordmark/ui/camera_capture.dart';

void main() {
  final photo = Uint8List.fromList(
    img.encodeJpg(img.Image(width: 30, height: 40)),
  );

  testWidgets('each shot offers another photo or finishes without saving', (
    tester,
  ) async {
    bool? again;
    var count = 1;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                again = await askForNextPhoto(
                  context,
                  photo: photo,
                  count: count,
                  maxPhotos: 10,
                );
              },
              child: const Text('촬영'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('촬영'));
    await tester.pumpAndSettle();
    expect(find.text('사진 1장 추가됨'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    await tester.tap(find.text('한 장 더 촬영'));
    await tester.pumpAndSettle();
    expect(again, isTrue);
    count = 2;
    await tester.tap(find.text('촬영'));
    await tester.pumpAndSettle();
    expect(find.text('사진 2장 추가됨'), findsOneWidget);
    await tester.tap(find.text('촬영 완료'));
    await tester.pumpAndSettle();
    expect(again, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('photo limit offers finish and dismissing stops capture', (
    tester,
  ) async {
    bool? again;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                again = await askForNextPhoto(
                  context,
                  photo: photo,
                  count: 20,
                  maxPhotos: 20,
                );
              },
              child: const Text('촬영'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('촬영'));
    await tester.pumpAndSettle();
    expect(find.text('사진 20장 추가됨'), findsOneWidget);
    expect(find.text('한 장 더 촬영'), findsNothing);
    expect(find.text('촬영 완료'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(again, isFalse);
    expect(tester.takeException(), isNull);
  });
}
