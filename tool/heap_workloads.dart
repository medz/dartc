part of 'heap_bench.dart';

List<BenchmarkProgram> _programs(Directory dir) {
  final lists = referenceSources('bench/lists.md', dir);
  final many = File('${dir.path}/many.dart')
    ..writeAsStringSync(
      File('test/crossing/objects.dart')
          .readAsStringSync()
          .replaceFirst('i < 20000;', 'i < 2000000;'),
    );
  return [
    (name: 'short', entry: File(lists('program.dart')), args: []),
    (name: 'kept', entry: File('bench/programs/kept.dart'), args: []),
    (name: 'mixed', entry: File('test/crossing/publish.dart'), args: []),
    (name: 'many', entry: many, args: []),
    (name: 'scalar', entry: File('test/parallel/pair.dart'), args: ['a', 'b']),
    (name: 'crossing', entry: File('test/crossing/objects.dart'), args: []),
    for (final n in ['objects', 'wide', 'links'])
      (name: n, entry: File('test/collection/$n.dart'), args: []),
    ...benchmarkPrograms(
      Directory('bench').absolute.uri,
      dir,
    ).where((p) => p.name != 'kept'),
  ];
}

ExpectedOutput _answer(BenchmarkProgram p) {
  int squares(int n) => n * (n + 1) * (2 * n + 1) ~/ 6;
  int wide(int n) => 4 * triangular(n) + 99 * n;
  return switch (p.name) {
    'short' => .new('${40000 * triangular(1000)}\n'),
    'mixed' => .new('${40000 * (triangular(1001) + 1)}\n'),
    'crossing' => .new('${_objects(20000)}\n'),
    'many' => .new('${_objects(2000000)}\n'),
    'scalar' => .new('${squares(100) + squares(101)}\n'),
    'wide' => .new('${wide(300) + 8 * wide(500)}\n'),
    'links' => .new('0\n0\n${triangular(2049) + 7 * 2049}\n'),
    'objects' => .new('${_retained()}\n'),
    _ => benchAnswer(p.name, p.args),
  };
}

// One 100-node list per invocation including the base case. Each other
// list contributes its triangular sum. The two distinct holders dispatch
// to 1 and 2 and both retain a three-node chain.
int _retained() {
  var total =
      301 * triangular(100) +
      triangular(2000) +
      6 * triangular(4000) +
      12 +
      2 * triangular(3);
  for (var n = 1; n <= 300; n++) {
    total += triangular(50) + triangular(10) + 30;
    for (var d = 0; d <= 10; d++) {
      total += (n + d) * (n < 20 ? n + d : 2 + d);
    }
    total += n + triangular(3) + (n < 5 ? n * n : n);
    total += n < 100
        ? 7
        : n < 150
        ? 6
        : 10;
  }
  return total;
}

// Sum the scalar observations directly, without constructing a heap.
int _objects(int count) {
  var total = 0;
  for (var i = 0; i < count; i++) {
    final s = i % 40;
    final area = i.isEven ? 3 * (i % 50) : s * s;
    final other = 2 * (i % 60);
    total += area + (i.isEven ? 0 : s);
    total += (area > other ? area : other) + (area > 35 ? area : 35);
    total += (i % 100 == 0 ? -1 : i - 1) + (i % 3 == 0 ? 1 : 3);
    total += 2 * i + 1;
  }
  return total;
}

String _repeat(File input, int from, int to) {
  final code = input.readAsStringSync();
  final count = RegExp(r'\b' + from.toString() + r'\b');
  final found = count.allMatches(code).single;
  return code.replaceRange(found.start, found.end, '$to');
}

(Set<String>, Set<String>, List<(String, String)>) _mixedCalls(String name) {
  final bodies = switch (name) {
    'mixed' => {'install', 'build', 'sum'},
    'heap' => {'combine', 'first', 'update'},
    'values' => {'choose', 'outer', 'score'},
    'ownership' => {'next', 'across', 'respond'},
    'observations' => {'fresh', 'across'},
    'many' || 'crossing' => {'area', 'side', 'larger', 'second', 'link'},
    _ => <String>{},
  };
  final edges = switch (name) {
    'mixed' => [('install', 'publish')],
    'values' => [('outer', 'append')],
    'ownership' => [('across', 'register'), ('across', 'nativeCall')],
    'observations' => [('across', 'collectInCaller')],
    _ => <(String, String)>[],
  };
  final incoming = switch (name) {
    'mixed' => {'install', 'sum'},
    'values' => {'outer', 'choose'},
    _ => bodies,
  };
  return (bodies, incoming, edges);
}
