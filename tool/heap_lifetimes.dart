part of 'heap_bench.dart';

const _resources = {'leases', 'anchors'};
const _lifetimes = {..._resources, 'callback', 'events', 'properties'};

extension on _Comparison {
  Future<void> _lifetime(String name) async {
    print('\n## $name\n');
    final suite = name == 'callback' ? 'crossing' : 'collection';
    final entry = File('test/$suite/$name.dart').absolute;
    final native = _resources.contains(name);
    final counts = native ? const [19, 8192, 32768] : const [1, 32768];
    final extract = referenceSources('bench/lifetimes.md', scratch);
    final kernels = switch (name) {
      'leases' || 'anchors' => const [('scoped', ''), ('leases', '-registry')],
      'properties' => const [('handles', ''), ('handles', '-reuse')],
      _ => const [('handles', '')],
    };
    final times = <String, Map<String, double>>{};
    for (final n in counts) {
      final id = n == counts.first
          ? name
          : n == counts.last
          ? 'long-$name'
          : '$name-$n';
      final source = n == counts.first
          ? entry
          : (File(path('$id.dart'))..writeAsStringSync(
              native
                  ? _resourceInput(entry, n)
                  : repeatedOperation(name, entry, n),
            ));
      final answer = _lifetimeAnswer(name, n);
      final work = native ? n + 1 : n;
      final program = (await _measure(
        (name: name, entry: source, args: []),
        id,
        answer,
        work,
      ))!;
      for (final (stem, key) in kernels) {
        extract('$stem.h');
        final file = key.isEmpty
            ? program
            : File(program).copySync('$program$key').path;
        final current = _compareKernels(
          file,
          answer.value,
          work,
          (source) => [
            '-DREPEATS=$n',
            if (name == 'anchors') '-DWITNESS',
            if (key == '-reuse') '-DREUSE',
            if (stem == 'handles') '-D${name.toUpperCase()}',
            extract('$stem.caller.c'),
            extract('$stem.$source'),
          ],
        );
        if (n == counts.first) {
          times[key] = current;
        } else {
          _hot('$id$key', times[key]!, current, n - counts.first);
        }
      }
    }
  }
}

String _resourceInput(File entry, int n) {
  final source = relocatedInput(entry);
  const initial = 'repeat(release, 19,';
  final start = initial.allMatches(source).single.start;
  return source.replaceRange(
    start,
    start + initial.length,
    'repeat(release, $n,',
  );
}

// Keep the original finalizer, witness, exercise order and argument values.
String _iterativeCaller(File entry) {
  final source = relocatedInput(entry);
  const call = 'repeat(release,';
  // The recursive declaration can be local or imported. Only main changes.
  final main = 'void main('.allMatches(source).single.start;
  final start = call.allMatches(source, main).single.start;
  return '''
${source.replaceRange(start, start + call.length, 'iterate(release,')}
int iterate(NativeFinalizer release, int n, int total) {
  for (var i = n; i > 0; i--) {
    total = total + exercise(release, i - 1);
  }
  return total;
}
''';
}

// The callback adds n to itself. A full period offsets n by 0 through 7.
// A tail of r terms is short of the period average by r(8 - r).
ExpectedOutput _lifetimeAnswer(String name, int n) {
  final r = n % 8;
  final answer = switch (name) {
    'properties' => n * (41 * 10000 + 23 * 100 + 41),
    'callback' => 29 * n - r * (8 - r),
    'events' => 31 * n - r * (8 - r),
    // Exercise 19, respond(6), then ids from n - 1 through 0.
    'leases' || 'anchors' => 31 + triangular(n - 1),
    _ => throw ArgumentError.value(name),
  };
  return ExpectedOutput('$answer\n');
}
