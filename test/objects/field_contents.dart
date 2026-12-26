import 'dart:async';
import 'dart:collection';

// What a field holds is known only once the whole program is, and each field
// here gets null, or something else, by another way.

final class Side({final String? host, final int? port, final Object? more}) {
  String get name => switch (host) {
    final host? => 'to $host',
    null => 'a server',
  };
}

final class Never(final String? text, final Never? next) {
  String tell() => text == null ? 'nothing' : 'text $text';
  int depth() => next == null ? 0 : 1 + next!.depth();
}

/// Reads before anything is written.
final class Filled() {
  String? text;
  int? count;
  bool? flag;
  void Function(String)? log;
  (int, String)? pair;
  double? part;
  List<int>? numbers;
  Object? any;

  String tell() {
    log?.call('telling');
    return '${text ?? '-'} ${count ?? '-'} ${flag ?? '-'} ${pair?.$2 ?? '-'} '
        '${part ?? '-'} ${numbers?.length ?? '-'} ${any ?? '-'}';
  }
}

void fill(Filled it) => it
  ..text = 'text'
  ..count = 0
  ..flag = false
  ..log = print
  ..pair = (1, 'one')
  ..part = 0.0
  ..numbers = []
  ..any = 0;

void empty(Filled it) => it
  ..text = null
  ..count = null
  ..flag = null
  ..log = null
  ..pair = null
  ..part = null
  ..numbers = null
  ..any = null;

final class const Fixed(final String? text, [final Fixed? next, final int? n]);

const chain = Fixed('a', Fixed(null, Fixed('c'), 3));

enum Level(final String? label, final int? weight) {
  low(null, 1),
  high('high', null);

  String tell() => '${label ?? 'no label'} ${weight ?? 'no weight'}';
}

mixin Named {
  String? name;
  String? alias = 'alias';
  String called() => name ?? alias ?? 'nobody';
}

class Cat with Named {}

class Dog with Named {
  @override
  String? get alias => null;
}

class Base(final Object? held);

class Below(super.held, {this.other}) extends Base {
  final Base? other;
}

class Holder<T>(T? value) {
  T? value = value;
  bool get isEmpty => value == null;
}

abstract class Shape {
  String? get name;
}

class Always(final String? name) implements Shape {}

class Sometimes(final String? name) implements Shape {}

extension type Wrapped(String? text) {
  String get shown => text ?? 'none';
}

class Mixed {
  final int? a;
  final int? b;
  Mixed(this.a) : b = a == null ? 1 : null;
  Mixed.same(int? both) : a = both, b = both;
  factory Mixed.none() = Mixed._;
  Mixed._() : this.same(null);
}

class Dynamic {
  String? text = 'text';
}

class Lazy {
  late String? text = _compute();
  late final Lazy? next;
  String? _compute() => null;
}

final class Link extends LinkedListEntry<Link> {
  final int? n;
  Link(this.n);
}

class Failing(final Object? cause) implements Exception {
  StackTrace? trace;
}

Stream<int?> events(Filled it) async* {
  yield it.count;
  await null;
  yield it.count;
}

Iterable<String?> texts(Filled it) sync* {
  yield it.text;
  yield it.text;
}

Future<void> main() async {
  print(Side(host: 'here').name);
  print(Never('last', null).tell());
  print(Never('a', Never('b', null)).depth());

  final it = Filled();
  print(it.tell());
  fill(it);
  print(it.tell());
  empty(it);
  print(it.tell());

  for (Fixed? f = chain; f != null; f = f.next) {
    print('${f.text ?? 'null'} ${f.n}');
  }
  for (final level in Level.values) {
    print(level.tell());
  }

  final cat = Cat(), dog = Dog();
  print('${cat.called()} ${dog.called()}');
  cat.name = 'Tom';
  print('${cat.called()} ${dog.called()}');
  cat
    ..name = null
    ..alias = null;
  print(cat.called());

  print(Below(null).held ?? 'nothing held');
  print(Below(1, other: Base(2)).other?.held);
  print(Below(1).other == null);

  print(Holder<int>(1).isEmpty);
  final held = Holder<String>('x');
  print(held.isEmpty);
  held.value = null;
  print(held.isEmpty);

  final shapes = <Shape>[Always('one'), Sometimes(null), Always('three')];
  for (final s in shapes) {
    print(s.name == null ? 'unnamed' : s.name!.length);
  }
  print('${Wrapped('w').shown} ${Wrapped(null).shown}');

  for (final m in [Mixed(1), Mixed(null), Mixed.same(2), Mixed.none()]) {
    print('${m.a} ${m.b} ${m.a == null} ${m.b == null}');
  }

  final dynamic d = Dynamic();
  print((d as Dynamic).text == null);
  final dynamic e = d;
  e.text = null;
  print(d.text == null);

  final lazy = Lazy();
  print(lazy.text ?? 'computed null');
  lazy
    ..text = 'set'
    ..next = null;
  print('${lazy.text} ${lazy.next}');

  final links = LinkedList<Link>()..addAll([Link(1), Link(null)]);
  print([for (final l in links) l.n ?? 'none']);
  print(links.first.previous == null);

  try {
    throw Failing(null);
  } on Failing catch (f, trace) {
    print(f.cause == null && f.trace == null);
    f.trace = trace;
    print(f.trace == null);
  }
  try {
    <int>[].first;
  } on StateError catch (e) {
    print(e.stackTrace == null);
  }

  final one = Filled()..count = 4;
  print(await events(one).toList());
  final two = Filled();
  scheduleMicrotask(() => two.count = 5);
  print(await events(two).toList());
  final walk = texts(two).iterator..moveNext();
  print(walk.current);
  two.text = 'late';
  walk.moveNext();
  print(walk.current);

  // The same names for a server only appear here.
  if (it.text == null) print(Side().name);
  if (it.count == null) print(Never(null, null).tell());
}
