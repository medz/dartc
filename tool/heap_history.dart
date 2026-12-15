part of 'heap_bench.dart';

const _structures = {'wide', 'links', 'objects'};
const _historical = {
  'lists',
  'sum',
  'record_sum',
  'sieve',
  'trees',
  ..._structures,
};

/// Keep the input from bench/run.dart intact. A second input scales
/// transient work while keeping the same startup and retained roots.
extension on _Comparison {
  Future<void> _history(
    BenchmarkProgram p,
    String binary,
    String answer,
    int work,
  ) async {
    final name = p.name;
    if (name == 'lists') {
      final small = _native(
        'short',
        binary,
        answer,
        work,
        rounds: (40000, work),
      );
      _hot('historical lists', small, _listTimes, 40000 - work);
      return;
    }

    final copies = switch (name) {
      'trees' => 4,
      _ when _structures.contains(name) => 64,
      _ => 8,
    };
    final more = work * copies;
    final source = File(path('long-$name.dart'));
    source.writeAsStringSync(_repeatEntry(p.entry, name, copies));
    final expected = _repeatedAnswer(name, answer, copies);
    final longer = path('long-$name');
    final before = path('before-long-$name');
    final old = _build(previous, source.path, before);
    _checkStrict(
      previous,
      (entry: source, name: name, args: p.args),
      'before-long-$name',
      old,
      expected,
    );
    final report = _build(compiler, source.path, longer);
    if (report != 'backend=ssa target=$_host') throw StateError(report);
    await _contract(name, source.path, longer, backend: report);
    if (!expected.accepts(_run(longer, p.args))) throw StateError(name);
    _strictImage(source.path, longer);
    compareExecutables(
      'long-$name',
      before,
      longer,
      p.args,
      expected,
      scratch,
      nativeTimer: timer,
      work: more,
    );
    if (!references) _sdk(name, source, more, expected, p.args);
    final kind = name == 'record_sum' ? 'sum' : name;
    for (final kernel in [
      kind,
      if (kind == 'sieve') ...['bytes', 'pairs', 'masks', 'packed'],
      if (kind == 'sum') ...['affine', 'decimal'],
      if (kind == 'trees') ...['layers', 'groups'],
      if (kind == 'objects' || kind == 'links') 'whole',
    ]) {
      final short = _reference(p, kernel, binary, answer, work, 1);
      final long = _reference(p, kernel, longer, expected.value, more, copies);
      _hot('$name ($kernel)', short, long, more - work);
    }
  }

  Map<String, double> _reference(
    BenchmarkProgram p,
    String kernel,
    String binary,
    String answer,
    int work,
    int copies,
  ) {
    final structure = _structures.contains(p.name);
    final extract = referenceSources(
      structure ? 'bench/structures.md' : 'bench/history.md',
      scratch,
    );
    final kind = p.name == 'record_sum' ? 'sum' : p.name;
    final decimal = kernel == 'decimal'
        ? referenceSources('bench/decimal.md', scratch)
        : null;
    final caller =
        decimal?.call('decimal.caller.c') ??
        extract(structure ? 'structures.c' : '$kind.caller.c');
    if (structure) extract('structures.h');
    if (kind == 'objects') extract('observations.h');
    final paired = kernel == 'pairs' || kernel == 'masks';
    final layers = kernel == 'layers' || kernel == 'groups';
    final stem = structure
        ? 'structures'
        : layers
        ? 'layers'
        : paired || kind == 'sum'
        ? kind
        : kernel;
    if (kind == 'trees') extract('tree.h');
    final fixed = kernel == 'affine' || decimal != null
        ? _fixedSum(work ~/ copies)
        : const <String>[];
    final arch = _host.split('-').last;
    for (final (tool, source) in [('c', 'kernel.c'), ('assembly', '$arch.S')]) {
      _run('clang', [
        '-O2',
        '-g0',
        '-fwrapv',
        if (p.name == 'record_sum') '-DRECORD',
        ...fixed,
        if (paired) '-DPAIRS',
        if (kernel == 'masks') '-DMASKS',
        if (kernel == 'packed') '-DPACKED',
        if (kernel == 'whole') '-DWHOLE',
        if (layers) '-DLAYERS',
        if (kernel == 'groups') '-DGROUPS',
        if (decimal != null && tool == 'assembly') '-DMANUAL',
        if (structure) '-D${kind.toUpperCase()}',
        if (kind == 'sum' || structure) '-DREPEATS=$copies',
        if (kind == 'sieve') '-DROUNDS=${4 * copies}',
        if (kind == 'trees') '-DEXTRA=${4 + copies.bitLength - 1}',
        caller,
        extract('$stem.$source'),
        if (decimal != null) decimal('decimal.$source'),
        '-o',
        path(tool),
      ]);
      _image(path(tool));
    }
    final oracle = File(path('expected'))..writeAsStringSync(answer);
    if (kernel != kind) binary = File(binary).copySync('$binary-$kernel').path;
    return compareReferences(
      base,
      binary,
      path('c'),
      path('assembly'),
      oracle.path,
      arguments: p.args,
      options: _strict,
      work: work,
      nativeTimer: timer,
    );
  }
}

// Specialize only the trip count. Advance the coefficients one step at
// a time, independently of both the optimizer and the answer calculation.
List<String> _fixedSum(int count) {
  var factor = 1, bias = 0;
  for (var i = 0; i < count; i++) {
    factor = (factor * 31) & 0x7fffffff;
    bias = (bias * 31 + i) & 0x7fffffff;
  }
  return ['-DFIXED_FACTOR=$factor', '-DFIXED_BIAS=$bias'];
}

String _repeatEntry(File source, String name, int copies) => switch (name) {
  'trees' => source.readAsStringSync().replaceFirst(
    'most - depth + 4',
    'most - depth + ${4 + copies.bitLength - 1}',
  ),
  _ =>
    '''
import '${source.absolute.uri}' as original;
void main(${name == 'sieve' || _structures.contains(name) ? '' : 'List<String> args'}) {
  for (var i = 0; i < $copies; i++) {
    original.main(${name == 'sieve' || _structures.contains(name) ? '' : 'args'});
  }
}
''',
};

ExpectedOutput _repeatedAnswer(String name, String answer, int copies) {
  if (name != 'trees') return ExpectedOutput(answer * copies);
  final lines = answer.trim().split('\n');
  return ExpectedOutput(
    [
      for (var d = 4; d <= 16; d += 4)
        '$d ${copies * ((2 << d) - 1) * (1 << (20 - d))}',
      lines.last,
      '',
    ].join('\n'),
  );
}
