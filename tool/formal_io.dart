part of 'formal.dart';

final class _IoSampleTask(final int id, final _IoSampleQueue queue)
    extends IoTask {
  @override
  int get file => id;

  @override
  bool advance() {
    queue.ran = id;
    return !queue.requeue;
  }
}

final class _IoSampleQueue() extends IoQueue {
  var index = -1, eligible = 0;
  var waiting = <int>[];
  int? ran;
  bool requeue = false;

  @override
  int firstReady(List<IoTask> tasks, int length, int microseconds) {
    waiting = [for (final task in tasks) (task as _IoSampleTask).id];
    eligible = length;
    return index < length ? index : -1;
  }

  /// Observes the queue without advancing a request. The wait sees the whole
  /// list; a run that finds nothing ready sees only the eligible prefix.
  String observe() {
    final result = ran == null ? 'none' : 'some $ran';
    index = -1;
    wait(0);
    final queued = waiting;
    eligible = 0;
    runOne();
    return '⟨$result, $queued, $eligible⟩';
  }
}

String _ioQueues() {
  final lines = ['import dartc.runtime.io_queue', 'open io_queue'];
  for (final first in [0, 1]) {
    for (final cancelDeferred in [false, true]) {
      final queue = _IoSampleQueue();
      final tasks = [for (var id = 1; id <= 4; id++) _IoSampleTask(id, queue)];
      final trace = <String>[];
      void check(String action, void Function() execute) {
        queue.ran = null;
        execute();
        trace.add('  ($action, ${queue.observe()})');
      }

      void add(int id) => check('.add $id', () => queue.add(tasks[id - 1]));
      void cancel(int id) =>
          check('.cancel $id', () => queue.remove(tasks[id - 1]));
      void run(int index, {bool requeue = false}) => check(
        '.run $index $requeue',
        () => queue
          ..index = index
          ..requeue = requeue
          ..runOne(),
      );
      void turn() => check('.turn', () => queue.happened);

      add(1);
      add(2);
      turn();
      add(3);
      run(2); // New work is outside the prefix.
      run(first, requeue: true);
      run(2); // The requeued request is outside it too.
      cancel(cancelDeferred ? 3 : 2 - first);
      cancel(4); // Missing request.
      run(0);
      turn();
      run(0);
      run(0);
      run(0); // No eligible requests remain.

      lines.add(
        'example : accepts ([], []) [\n'
        '${trace.join(',\n')}\n] = true := by decide +kernel',
      );
    }
  }
  return '${lines.join('\n')}\n';
}
