// A field after a prefix is not one of `this`, so a closure that writes it
// needs no receiver, which a static function does not have.
import 'dart:async';

R call<R>(R Function(int) function) => function(1);

final class Counter() {
  int count = 0;
  late final int first;
  Counter? next;

  static Counter count3() {
    final counter = Counter();
    call((value) {
      counter.count = value;
    });
    call((value) => counter.count += value);
    call((_) => counter.count++);
    return counter;
  }

  static final Counter two = () {
    final counter = Counter();
    call((_) => ++counter.count);
    call((_) => counter.next = Counter()..count = 1);
    counter.count += counter.next!.count;
    return counter;
  }();

  factory from(int start) {
    final counter = Counter();
    call((_) => counter.count = start);
    return counter;
  }

  static Future<Counter> listen(Stream<int> values) async {
    final counter = Counter();
    await values.first.then((value) {
      counter.first = value;
      Stream.value(value).listen((value) {
        final last = value;
        if (last > 0) print('heard $last');
      }, onError: (_) {});
    });
    return counter;
  }

  /// The closure has both the receiver and another object.
  void give(Counter other) {
    call((_) {
      other.count = count;
      count = 0;
    });
  }
}

extension Counters on Counter {
  static Counter four() {
    final counter = Counter();
    call((_) => counter.count = 4);
    return counter;
  }
}

Future<void> main() async {
  print(Counter.count3().count);
  print(Counter.two.count);
  print(Counter.from(5).count);
  final counter = await Counter.listen(Stream.value(3));
  print(counter.first);
  print(Counters.four().count);
  Counter.from(6).give(counter);
  print(counter.count);
}
