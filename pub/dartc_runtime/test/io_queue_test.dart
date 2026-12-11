import 'package:dartc_runtime/io_queue.dart';
import 'package:test/test.dart';

final class _Request(final bool ready, final bool Function() run)
    extends IoTask {
  @override
  int get file => 0;

  @override
  bool advance() => run();
}

final class _Queue() extends IoQueue {
  @override
  int firstReady(List<IoTask> tasks, int length, int microseconds) {
    for (var i = 0; i < length; i++) {
      if ((tasks[i] as _Request).ready) return i;
    }
    return -1;
  }
}

void main() {
  test('new work does not use a waiting descriptor’s slot', () {
    final queue = _Queue();
    final seen = <int>[];
    queue.add(_Request(false, () => throw StateError('not ready')));
    queue.add(
      _Request(true, () {
        seen.add(1);
        queue.add(
          _Request(true, () {
            seen.add(2);
            return true;
          }),
        );
        return true;
      }),
    );

    expect(queue.happened, 2);
    expect(queue.runOne(), isTrue);
    expect(queue.runOne(), isFalse);
    expect(seen, [1]);
    expect(queue.happened, 2);
    expect(queue.runOne(), isTrue);
    expect(seen, [1, 2]);
  });

  test(
    'cancelling older work shrinks the turn; newer cancellations do not',
    () {
      final queue = _Queue();
      final cancelled = _Request(true, () => throw StateError('cancelled'));
      final done = _Request(true, () => true);
      queue.add(cancelled);
      queue.add(done);

      expect(queue.happened, 2);
      final newer = _Request(true, () => throw StateError('cancelled'));
      queue.add(newer);
      queue.remove(newer);
      queue.remove(cancelled);
      queue.add(_Request(true, () => true));
      expect(queue.runOne(), isTrue);
      expect(queue.runOne(), isFalse);
      expect(queue.happened, 1);
      expect(queue.runOne(), isTrue);
    },
  );

  test('an incomplete ready request is revisited in the next turn', () {
    final queue = _Queue();
    var attempts = 0;
    queue.add(_Request(true, () => ++attempts == 2));

    expect(queue.happened, 1);
    expect(queue.runOne(), isTrue);
    expect(queue.runOne(), isFalse);
    expect(attempts, 1);
    expect(queue.happened, 1);
    expect(queue.runOne(), isTrue);
    expect(queue.keepsAlive, isFalse);
  });
}
