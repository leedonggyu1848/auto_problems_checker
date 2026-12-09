import 'dart:async';
import 'dart:collection';

import 'grading_status.dart';

class GradingQueue {
  final int concurrency;
  final DateTime Function() clock;
  GradingQueue({required this.concurrency, required this.clock});
  final _stages = <String, GradingStatus>{};
  final _sendingSince = <String, DateTime>{};
  late final stages = UnmodifiableMapView(_stages);
  bool isActive(String id) => _stages[id]?.isActive ?? false;

  void enqueue(Set<String> ids) {
    if (ids.any(isActive)) throw StateError('Already queued');
    if (!_stages.values.any((stage) => stage.isActive)) _stages.clear();
    for (final id in ids) {
      _stages[id] = GradingStatus.waiting;
    }
  }

  void markSending(String id) {
    if (_stages[id] != GradingStatus.waiting) {
      throw StateError('Expected waiting: $id');
    }
    _sendingSince[id] = clock();
    _stages[id] = GradingStatus.sending;
  }

  void markCompleted(String id) {
    if (_stages[id] != GradingStatus.sending) {
      throw StateError('Expected sending: $id');
    }
    _stages[id] = GradingStatus.completed;
    _sendingSince.remove(id);
  }

  // Reservation or storage failure can interrupt an item before its send.
  void markFailed(String id) {
    if (!isActive(id)) throw StateError('Expected active: $id');
    _stages[id] = GradingStatus.failed;
    _sendingSince.remove(id);
  }

  int _activeSends = 0;
  final _slotWaiters = Queue<Completer<void>>();
  Duration? sendingElapsed(String id) {
    final since = _sendingSince[id];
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
