// A number that can be null or of either type keeps its value and its type in
// locals, results, fields, captures, lists and joins.
import 'dart:math';

num sum(num a, num b) => a + b;
int? half(int n) => n % 2 == 0 ? n ~/ 2 : null;
double? ratio(int a, int b) => b == 0 ? null : a / b;
num? pick(int n) => switchy(n) ? n : (n > 5 ? n * 1.5 : null);
bool switchy(int n) => n < 3;
bool? tri(int n) => n == 0 ? null : n > 3;
Object? any(int n) => n == 0
    ? null
    : n == 1
    ? 7
    : n == 2
    ? 2.5
    : n == 3
    ? 'str'
    : n == 4
    ? true
    : Box(n, null, n);
num add(num a, num b) => a - b * 2 / 1;

final class Box(final int? a, final bool? d, final Object? e) {
  num? late;
  int? cleared;
  @override
  String toString() => 'Box($a $d $e $late $cleared)';
}

int? total(List<int?> items) {
  int? sum;
  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    if (item == null) continue;
    sum = (sum ?? 0) + item;
  }
  return sum;
}

/// The function goes on in its own frame with both words of the number.
num? last(List<num?> items, int i, num? found) =>
    i == items.length ? found : last(items, i + 1, items[i] ?? found);

String kind(Object? o) {
  if (o is int) return 'int ${o + 1}';
  if (o is double) return 'double ${-o}';
  if (o is bool) return 'bool ${!o}';
  if (o is String) return 'string ${o.length}';
  return o == null ? 'null' : 'object';
}

int pairs((int?, num) p) => (p.$1 ?? -1) + (p.$2 is int ? 1 : 2);
(int, double) both(int n) => (n, n / 4);

void main(List<String> args) {
  final n = args.length;
  print(half(n + 4));
  print(half(n + 5));
  print(ratio(1, n));
  print(ratio(n + 1, n + 4));
  for (var i = 0; i < 8; i++) {
    print('${pick(i)} ${tri(i)} ${any(i)} ${kind(any(i))}');
  }
  print(sum(1, 2));
  print(sum(1, 2.5));
  print(add(n + 5, 1));
  num acc = 0;
  for (var i = 0; i < 5; i++) {
    acc += i == 2 || i == 4 ? 0.5 : i;
  }
  print(acc);
  int? count;
  count ??= 4;
  count++;
  print(count);
  print(total([1, null, 3, n]));
  print(total([null]));
  print(total([]));
  print(last([1, null, 2.5, null], n, null));
  final box = Box(half(n + 1), tri(n), pick(4));
  print(box);
  box.late = 3;
  print(box.late == 3.0);
  box.late = ratio(n, 0);
  box.cleared ??= 9;
  print(box);
  num? shared = n;
  bool? flag;
  void set(num? v) {
    shared = v;
    flag = v == null;
  }

  print('$shared $flag');
  set(2.5);
  print('$shared $flag');
  set(null);
  print('$shared $flag');
  final Object? o = any(n + 1);
  print(o == 7);
  print(o as num);
  print((any(n ~/ 2 + 2) as num) == 2.5);
  print(half(n + 2) == 1);
  print(half(n + 1) == null);
  print(half(n + 1) == half(n + 3));
  print(pick(7) == 10.5);
  print(identical(pick(7), 10.5));
  print(tri(n) == tri(n + 1));
  print(pairs((half(n + 2), 2)));
  print(pairs((null, 2.0)));
  final r = both(n + 3);
  print('${r.$1} ${r.$2}');
  final nums = <num>[1, 2.5];
  nums.add(n);
  nums[0] += 0.5;
  print('${nums[0]} ${nums[1]} ${nums[2]} ${nums.length}');
  final flags = <bool?>[true, null, false];
  print('${flags[0]} ${flags[1]} ${flags[2]}');
  dynamic d = n < 2 ? 3 : 'x';
  int i = d;
  print(i);
  print(half(n + 1)?.isEven);
  print(half(n + 2)?.isEven);
  for (final num x in [n + 9, -7.5]) {
    final dynamic y = x.remainder(4);
    print('$y ${3.remainder(y)} ${pow(x, 2)} ${pow(2, x)} ${sqrt(x.abs())}');
  }
}
