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
                  : _repeatOperation(name, entry, n),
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

String _relocate(File entry) => entry.readAsStringSync().replaceAllMapped(
  RegExp("import '(?!dart:)([^']+)'"),
  (m) => "import '${entry.uri.resolve(m[1]!)}'",
);

String _resourceInput(File entry, int n) {
  final source = _relocate(entry);
  const initial = 'repeat(release, 19,';
  final start = initial.allMatches(source).single.start;
  return source.replaceRange(
    start,
    start + initial.length,
    'repeat(release, $n,',
  );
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

// Only long inputs replace the final print with a sum. Leave every
// intermediate observation, including callback errors, in place.
String _repeatOperation(String name, File entry, int n) {
  final (seed, expression) = switch (name) {
    'properties' => ('Key(3)', 'Key(i + 3)'),
    'callback' => ('args.length + 10', '10 + (i & 7)'),
    'events' => ('args.length == 1 ? 60000000 : 6', '6 + (i & 7)'),
    _ => throw ArgumentError.value(name),
  };
  final code = _relocate(entry);
  final main = RegExp(r'void main\(.*\) \{').allMatches(code).single;
  final sample = code.substring(main.end);
  final result = RegExp(r'  print\((.*)\);\n\}\s*$').allMatches(sample).single;
  final body = '${sample.substring(0, result.start)}  return ${result[1]};';
  final at = seed.allMatches(body).single.start;
  return '''
${code.substring(0, main.start)}int exercise(int i) {${body.replaceRange(at, at + seed.length, expression)}
}

void main() {
  var value = 0;
  for (var i = 0; i < $n; i++) {
    value += exercise(i);
  }
  print(value);
}
''';
}
