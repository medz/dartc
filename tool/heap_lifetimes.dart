part of 'heap_bench.dart';

const _lifetimes = {'leases', 'anchors'};

extension on _Comparison {
  Future<void> _resources(String name) async {
    print('\n## $name\n');
    final entry = File('test/collection/$name.dart').absolute;
    final times = <String, Map<String, double>>{};
    for (final n in [19, 8192, 32768]) {
      final id = switch (n) {
        19 => name,
        8192 => '$name-$n',
        _ => 'long-$name',
      };
      final source = n == 19
          ? entry
          : (File(path('$id.dart'))
              ..writeAsStringSync(_resourceInput(entry, n)));
      final work = n + 1;
      // One exercise with id 19, 6 + (sum(6) - sum(5)), and n-1 through 0.
      final answer = ExpectedOutput('${31 + triangular(n - 1)}\n');
      final p = (name: name, entry: source, args: const <String>[]);
      final before = _prior(p, id, answer);
      final product = path(n == 19 ? 'dartc-$id' : id);
      final report = _build(compiler, source.path, product);
      if (report != 'backend=ssa target=$_host') throw StateError(report);
      final strict = _checkStrict(compiler, p, id, report, answer)!;
      if (_hash(strict) != _hash(product)) {
        throw StateError('Strict output differs for $id.');
      }
      await _contract(name, source.path, product, backend: report);
      _measureChange(id, before, strict, p.args, answer, work);
      if (!references) _sdk(name, source, work, answer, p.args);
      for (final variant in ['scoped', 'leases']) {
        final key = variant == 'scoped' ? '' : '-registry';
        final basename = n == 32768 ? '$id$key' : 'strict-$id$key';
        final file = path(basename);
        if (file != strict) File(strict).copySync(file);
        final current = _resourceReference(
          file,
          variant,
          n,
          answer,
          name == 'anchors',
        );
        if (n == 19) {
          times[key] = current;
        } else {
          _hot('$id$key', times[key]!, current, n - 19);
        }
      }
    }
  }

  Map<String, double> _resourceReference(
    String file,
    String stem,
    int repeats,
    ExpectedOutput answer,
    bool witness,
  ) {
    final source = referenceSources('bench/lifetimes.md', scratch);
    source('$stem.h');
    final arch = _host.split('-').last;
    for (final (tool, ext) in [('c', 'kernel.c'), ('assembly', '$arch.S')]) {
      _run('clang', [
        '-O2',
        '-g0',
        '-fwrapv',
        '-DREPEATS=$repeats',
        if (witness) '-DWITNESS',
        source('$stem.caller.c'),
        source('$stem.$ext'),
        '-o',
        path(tool),
      ]);
      _image(path(tool));
    }
    final oracle = File(path('expected'))..writeAsStringSync(answer.value);
    return compareReferences(
      base,
      file,
      path('c'),
      path('assembly'),
      oracle.path,
      options: _strict,
      nativeTimer: timer,
      work: repeats + 1,
    );
  }
}

String _resourceInput(File entry, int n) {
  final source = entry.readAsStringSync();
  const initial = 'repeat(release, 19,';
  final start = initial.allMatches(source).single.start;
  return source
      .replaceRange(start, start + initial.length, 'repeat(release, $n,')
      .replaceAllMapped(
        RegExp("import '(?!dart:)([^']+)'"),
        (m) => "import '${entry.uri.resolve(m[1]!)}'",
      );
}
