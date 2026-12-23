@DefaultAsset('package:example/add')
library;

import 'dart:ffi';

import 'loops.dart' show pair;

/// The library gives 100 more for each call.
@Native<Int32 Function(Int32)>(symbol: 'abs')
external int counted(int x);

@Native<Int64 Function(Int64, Int64)>()
external int add(int x, int y);

/// The library is loaded at the first call. Work before and after it overlaps,
/// and the calls stay in order.
void main(List<String> args) {
  final n = int.parse(args.single);
  final before = pair(n, n + 1), first = counted(1);
  final between = pair(n, n + 1), second = counted(2);
  print([before, first, between, second, add(before, -between)]);
}
