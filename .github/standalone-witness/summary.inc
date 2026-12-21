// Offline only. The runner copies the unmodified measurement and comparison
// functions into build/ so this report uses the repository's actual policy.
part of 'compare.dart';

typedef _Record = Map<String, dynamic>;

class _Arm(final String name) {
  final values = <_Reading>[];
  final files = <int>[];
  final texts = <int>[];

  void image(int? size, int? text) {
    if (size != null) files.add(size);
    if (text != null) texts.add(text);
  }

  void append(_Record raw, {bool inner = false}) {
    final ns = inner ? (raw['inner_s'] * 1e9).round() : raw['ns'];
    values.add(_Reading(ns, raw['rss']));
  }

  static _Arm decode(_Record a) {
    final arm = _Arm(a['name']);
    arm.image(a['fileBytes'], a['textBytes']);
    final ns = a['nanoseconds'] as List, rss = a['rssBytes'] as List;
    if (ns.length != rss.length) throw FormatException(arm.name);
    for (final (i, time) in ns.indexed) {
      arm.values.add(_Reading(time, rss[i]));
    }
    return arm;
  }

  _Arm combine(_Arm more) {
    if (name != more.name ||
        files.single != more.files.single ||
        texts.single != more.texts.single) {
      throw FormatException('Changed binary for $name');
    }
    return _Arm(name)
      ..image(files.single, texts.single)
      ..values.addAll(values)
      ..values.addAll(more.values);
  }
}

class _Series(
  final String input,
  final String target,
  final String kind,
  final String program,
  final int work,
) {
  final arms = <String, _Arm>{};

  _Arm arm(String label) => arms.putIfAbsent(label, () => _Arm(label));

  void indexed(_Record row, List<_Arm>? first) {
    for (final _Record raw in row['arms']) {
      final a = _Arm.decode(raw);
      if (arms.containsKey(a.name)) throw FormatException(a.name);
      arms[a.name] = a;
    }
    if (first == null) {
      report(arms.values.first.name);
      return;
    }
    final previous = first.first.values.length;
    final width = arms.values.first.values.length ~/ previous;
    if (width * previous != arms.values.first.values.length ||
        first.length != arms.length) {
      throw FormatException(program);
    }
    report(first.first.name, label: 'batches', width: width);
    for (final a in first) {
      arms[a.name] = a.combine(arms[a.name]!);
    }
    report(first.first.name, label: 'all');
  }

  void report(String base, {String? label, int width = 1}) {
    final n = arms[base]!.values.length;
    if (n == 0 ||
        width <= 0 ||
        n % width != 0 ||
        arms.values.any((a) => a.values.length != n)) {
      throw FormatException('Unpaired samples in $program');
    }
    final samples = {
      for (final a in arms.values)
        a.name: width == 1
            ? _Sample(a.values)
            : _Sample(a.values).batches(width),
    };
    final b = samples[base]!, c = samples['control']!;
    for (final arm in arms.values) {
      final a = samples[arm.name]!;
      final compare = arm.name != base && arm.name != 'control';
      final noise =
          (b.median - c.median).abs() +
          2 * max(a.spread, max(b.spread, c.spread));
      final ratio = b.median > 0;
      print(
        [
          input,
          target,
          label ?? kind,
          program,
          work,
          arm.name,
          base,
          n ~/ width,
          width,
          (a.median * 1000).toStringAsFixed(1),
          (a.spread * 1000).toStringAsFixed(1),
          a.rss,
          for (final bytes in [arm.files, arm.texts]) ...[
            bytes.isEmpty ? '' : bytes.reduce(min),
            bytes.isEmpty ? '' : bytes.reduce(max),
          ],
          if (work > 0) a.median * 1000 / work else '',
          if (a.median > 0) work * 1e6 / a.median else '',
          if (ratio) (a.median - b.median) * 100 / b.median else '',
          if (ratio && compare) 100 * noise / b.median else '',
          if (compare) _verdict(b, a, c).split(' ').first else '',
        ].join('\t'),
      );
    }
  }
}

// The callback observer keeps several trials in one round. Use its median
// per round and the maximum resident bytes. Its second field is CPU time
// for a compile or a lifetime case, wall time inside the two marks otherwise.
void _callbackRows(File file, String target, String input) {
  final lifecycle = input == 'lifetime.jsonl';
  final compile = input == 'sdk-compile.jsonl';
  final cpu = lifecycle || compile;
  final base = lifecycle
      ? 'default'
      : input.startsWith('sdk')
      ? 'sdk'
      : 'c';
  final sizes = <String, _Record>{};
  for (final line in File.fromUri(
    file.uri.resolve('sizes.jsonl'),
  ).readAsLinesSync()) {
    final _Record row = jsonDecode(line);
    sizes[row['name']] = row;
  }
  final compiled = <(String, String), List<_Record>>{};
  if (compile) {
    final log = File.fromUri(file.uri.resolve('client-images.jsonl'));
    for (final line in log.readAsLinesSync()) {
      final _Record row = jsonDecode(line);
      final key = (row['case'] as String, row['runner'] as String);
      (compiled[key] ??= []).add(row['image']);
    }
  }
  final series = <(String, String), _Series>{};
  for (final line in file.readAsLinesSync()) {
    final _Record row = jsonDecode(line);
    final String name = row['case'], arm = row['runner'];
    final suffix = name.split('-').last;
    final count = compile ? 1 : int.parse(suffix);
    final phase = name.startsWith('listener-') ? 'async' : 'sync';
    final prefix = lifecycle ? name : phase;
    final runner = arm == 'aa' ? 'control' : arm;
    final label = runner == 'control' ? base : runner;
    // The first compile for each independent arm is its warmup.
    final image = compile
        ? compiled[(name, arm)]![(row['round'] as int) + 1]
        : sizes['$prefix-$label']!;
    final rss = (row['rss'] as List).cast<int>();
    for (final field in ['ns', 'hot']) {
      final metric = field == 'ns'
          ? 'elapsed'
          : cpu
          ? 'cpu'
          : 'hot';
      final s = series.putIfAbsent((
        name,
        metric,
      ), () => _Series(input, target, 'callback-$metric', name, count));
      final a = s.arm(runner);
      final samples = (row[field] as List).cast<int>().toList()..sort();
      if (samples.length != rss.length ||
          samples.length.isEven ||
          a.values.length != row['round']) {
        throw FormatException('Unpaired $name $runner');
      }
      a.image(image['size'], image['text']);
      a.values.add(_Reading(samples[samples.length ~/ 2], rss.reduce(max)));
    }
  }
  for (final group in series.values) {
    if (group.arms[base]!.values.length != 11) {
      throw FormatException('Missing callback rounds in $file');
    }
    group.report(base);
  }
}

void _oneFile(File file, String target) {
  final input = file.uri.pathSegments.last;
  if (file.parent.uri.pathSegments.contains('metrics') &&
      const {
        'native.jsonl',
        'lifetime.jsonl',
        'sdk.jsonl',
        'sdk-compile.jsonl',
      }.contains(input)) {
    return _callbackRows(file, target, input);
  }
  final pairs = <(String, String), _Series>{};
  final initial = <String, List<_Arm>>{};
  final images = <String, _Record>{};
  _Series series(String kind, String program, [int work = 1]) =>
      pairs.putIfAbsent((
        kind,
        program,
      ), () => _Series(input, target, kind, program, work));
  for (final line in file.readAsLinesSync()) {
    final _Record row = jsonDecode(line);
    final kind = row['kind'], name = row['program'];
    if (row['target'] != null &&
        row['target'] != target &&
        row['arms'] != null) {
      throw FormatException('Wrong target in $file');
    }
    if (kind == 'short' && row['round'] >= 0) {
      if (row['exit'] != 0) throw FormatException(name);
      series(kind, name, row['work']).arm(row['arm']).append(row);
    } else if (kind == 'short-files') {
      for (final _Record image in row['images']) {
        pairs[('short', name)]!.arms[image['name']]!.image(
          image['fileBytes'],
          image['textBytes'],
        );
      }
    } else if (row['arms'] is List) {
      final s = _Series(input, target, kind, name, row['work'] ?? 1);
      s.indexed(row, kind == 'extended' ? initial[name]! : null);
      if (kind == 'native') initial[name] = s.arms.values.toList();
    } else if (input == 'fresh.jsonl' && row['arm'] != 'strict') {
      if (row['code'] != 0 || row['run']['code'] != 0) {
        throw FormatException(row['name']);
      }
      for (final step in ['compile', 'run']) {
        final part = step == 'run' ? row['run'] : row;
        series('fresh-$step', row['name']).arm(row['arm'])
          ..image(row['image']['size'], row['image']['text'])
          ..append(part['cost']);
      }
    } else if (row['compiler'] is String && row.containsKey('text')) {
      images[row['compiler']] = row;
    } else if (row.containsKey('inner_s')) {
      if (row['code'] != 0) throw FormatException('Self build failed');
      final compiled = images.values.where((i) => i['sha256'] == row['sha256']);
      for (final label in ['inner', 'elapsed']) {
        series('build-$label', 'dartc').arm(row['arm'])
          ..image(row['size'], compiled.firstOrNull?['text'])
          ..append(row, inner: label == 'inner');
      }
    }
  }
  for (final s in pairs.values) {
    // A single invocation for correctness is not a timing comparison.
    if (s.kind.startsWith('fresh-') && !s.arms.containsKey('SDK')) continue;
    final base = s.kind == 'short'
        ? 'c'
        : s.kind.startsWith('fresh-')
        ? 'dartc'
        : s.arms.containsKey('serial')
        ? 'serial'
        : 'before';
    s.report(base);
  }
}

void main(List<String> args) {
  print(
    'input\ttarget\tkind\tprogram\twork\tarm\tbaseline\trounds\tbatch'
    '\tmedian_ns\tspread_ns\tpeak_rss_B\tfile_min_B\tfile_max_B'
    '\ttext_min_B\ttext_max_B\tns_per_unit\tunits_per_second'
    '\tdelta_pct\tnoise_pct\tverdict',
  );
  final target = args.first == '-' ? _target() : args.first;
  for (final path in args.skip(1)) {
    _oneFile(File(path), target);
  }
}
