import 'dart:async';
import 'dart:collection';

import 'grading_status.dart';

class GradingQueue {
  final int concurrency;
  final DateTime Function() clock;
  GradingQueue({required this.concurrency, required this.clock});
  final stages = <String, GradingStatus>{};
  final sendingSince = <String, DateTime>{};
  int _activeSends = 0;
  final _slotWaiters = Queue<Completer<void>>();
  Duration? sendingElapsed(String id) {
    final since = sendingSince[id];
    return since == null ? null : clock().difference(since);
  }

  /// Waits for one of the [concurrency] send slots, first come first
  /// served across batches.
  Future<void> acquire() async {
    if (_activeSends < concurrency) {
      _activeSends++;
      return;
    }
    final turn = Completer<void>();
    _slotWaiters.add(turn);
    await turn.future;
  }

  /// Hands the slot to the next waiting item, or frees it.
  void release() {
    if (_slotWaiters.isNotEmpty) {
      _slotWaiters.removeFirst().complete();
    } else {
      _activeSends--;
    }
  }
}
