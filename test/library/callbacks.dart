// A library gives C functions of its own. One that has to run in the library
// takes its turn among the exports, on any thread. A listener's never waits.
import 'dart:async';
import 'dart:ffi';

import 'package:dartc/interop.dart';

typedef Order = Int Function(Pointer<Int32>, Pointer<Int32>);
typedef Step = Int64 Function(Int64);
typedef Notice = Void Function(Int64);

@Native<
  Void Function(Pointer<Int32>, Size, Size, Pointer<NativeFunction<Order>>)
>(symbol: 'qsort')
external void _sort(
  Pointer<Int32> base,
  int length,
  int size,
  Pointer<NativeFunction<Order>> order,
);

int _descending(Pointer<Int32> a, Pointer<Int32> b) => b.value - a.value;

final class Node(final int value, final Node? next);

int _sum(Node? node) {
  var sum = 0;
  for (; node != null; node = node.next) {
    sum += node.value;
  }
  return sum;
}

/// Sorts twice while it holds objects. The second order makes some as well.
@Export<Int64 Function(Pointer<Int32>, Int32)>()
int arrange(Pointer<Int32> numbers, int count) {
  Node? live;
  for (var i = 1; i <= count; i++) {
    live = Node(i, live);
  }
  _sort(numbers, count, 4, Pointer.fromFunction<Order>(_descending, 0));
  final kept = live;
  final odd = NativeCallable<Order>.isolateLocal((
    Pointer<Int32> a,
    Pointer<Int32> b,
  ) {
    final pair = Node(a.value, Node(b.value, kept));
    final first = pair.value.isOdd ? 0 : 1, second = pair.next!.value.isOdd;
    if (_sum(pair) != a.value + b.value + _sum(kept)) throw pair;
    return first != (second ? 0 : 1)
        ? first - (second ? 0 : 1)
        : a.value - b.value;
  }, exceptionalReturn: 0);
  _sort(numbers, count, 4, odd.nativeFunction);
  odd.close();
  return _sum(live);
}

var _total = 0;
Node? _last;
NativeCallable<Step>? _adder;

/// A function that adds to a total, for as long as C wants it.
@Export<Pointer<NativeFunction<Step>> Function(Int64)>()
Pointer<NativeFunction<Step>> openAdder(int scale) {
  final adder = NativeCallable<Step>.isolateLocal((int n) {
    if (n < 0) throw n;
    _last = Node(n * scale, null);
    _total += _last!.value;
    if (n > 1000) scheduleMicrotask(() => _total += n);
    return _total;
  }, exceptionalReturn: -1)..keepIsolateAlive = false;
  _adder = adder;
  return adder.nativeFunction;
}

@Export<Void Function()>()
void closeAdder() => _adder!.close();

@Export<Int64 Function(Int64)>()
int add(int n) => _total += n;

/// Calls [step], and tells whether what that scheduled waited for this.
@Export<Int64 Function(Pointer<NativeFunction<Step>>, Int64)>()
int through(Pointer<NativeFunction<Step>> step, int n) {
  final after = step.asFunction<int Function(int)>()(n);
  return after == _total ? after : -2;
}

/// Lets [start] have many threads send numbers, and returns when all came.
@Export<
  Void Function(
    Pointer<NativeFunction<Void Function(Pointer<NativeFunction<Notice>>)>>,
    Int64,
    Pointer<Int64>,
  )
>()
void gather(
  Pointer<NativeFunction<Void Function(Pointer<NativeFunction<Notice>>)>> start,
  int count,
  Pointer<Int64> sum,
) {
  var left = count;
  late final NativeCallable<Notice> listener;
  listener = NativeCallable<Notice>.listener((int n) {
    sum.value += n;
    if (--left == 0) listener.close();
  });
  start.asFunction<void Function(Pointer<NativeFunction<Notice>>)>()(
    listener.nativeFunction,
  );
}
