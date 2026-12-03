import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:wordmark/app_controller.dart';
import 'package:wordmark/data/local_store.dart';
import 'package:wordmark/data/vlm_provider.dart';
import 'package:wordmark/domain/grading_status.dart';
import 'package:wordmark/domain/models.dart';

class QueuedGrader extends VlmProvider {
  final calls = <Completer<String>>[];
  final firstStarted = Completer<void>(),
      secondStarted = Completer<void>(),
      thirdStarted = Completer<void>();
  @override
  Future<String> readStudent(
    ApiConfig config,
    List<Uint8List> pages,
    Map<String, dynamic> reference,
  ) {
    final response = Completer<String>();
    calls.add(response);
    (calls.length == 1
            ? firstStarted
            : calls.length == 2
            ? secondStarted
            : thirdStarted)
        .complete();
    return response.future;
  }
}

void main() {
  test('batch shows queued, sending, completion and failure counts and retries reset totals', () async {
    final root = await Directory.systemTemp.createTemp('grading-progress');
    addTearDown(() => root.delete(recursive: true));
    final provider = QueuedGrader();
    final c = AppController(LocalStore(root), provider: provider)
      ..config = const ApiConfig(Vendor.openai, 'vision', 'test');
    await c.addKey('Exam', keyItems({1: 'apple'}));
    final photo = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 10, height: 10)),
    );
    final a = await c.saveSubmission('Exam', 'A', [photo]);
    final b = await c.saveSubmission('Exam', 'B', [photo]);
    final grading = expectLater(
      c.gradeSubmissions([a.id, b.id]),
      throwsA(isA<ApiFailure>()),
    );
    expect(c.gradingStatus(a.id), GradingStatus.waiting);
    expect(c.gradingStatus(b.id), GradingStatus.waiting);
    expect(c.gradingSummary, contains('채점 진행 0/2'));
    await provider.firstStarted.future;
    expect(c.gradingStatus(a.id), GradingStatus.sending);
    expect(c.gradingStatus(b.id), GradingStatus.waiting);
    await expectLater(c.gradeSubmission(b.id), throwsFormatException);
    provider.calls.first.complete('{"ok":[1],"wrong":[]}');
    await provider.secondStarted.future;
    expect(c.gradingStatus(a.id), GradingStatus.completed);
    expect(c.gradingStatus(b.id), GradingStatus.sending);
    expect(c.gradingSummary, contains('채점 진행 1/2'));
    provider.calls.last.completeError(const ApiFailure('failed'));
    await grading;
    expect(c.gradingStatus(b.id), GradingStatus.failed);
    expect(c.gradingSummary, contains('채점 진행 2/2'));
    expect(c.gradingCount(GradingStatus.completed), 1);
    expect(c.gradingCount(GradingStatus.failed), 1);
    expect(c.isGrading(b.id), isFalse);
    final restarted = AppController(LocalStore(root));
    await restarted.initialize();
    expect(restarted.gradingStatus(a.id), GradingStatus.completed);
    expect(restarted.gradingStatus(b.id), GradingStatus.failed);
    final retry = c.gradeSubmission(b.id);
    expect(c.gradingTotal, 1);
    expect(c.gradingFinished, 0);
    await provider.thirdStarted.future;
    provider.calls.last.complete('{"ok":[1],"wrong":[]}');
    await retry;
    expect(c.gradingSummary, contains('채점 진행 1/1'));
    expect(c.gradingCount(GradingStatus.failed), 0);
  });
}
