import 'dart:io';

import '../format.dart';

String _run(String binary, List<String> arguments) {
  final result = Process.runSync(binary, arguments);
  if (result.exitCode != 0) {
    throw ProcessException(
      binary,
      arguments,
      '${result.stderr}',
      result.exitCode,
    );
  }
  return (result.stdout as String).trim();
}

double _median(List<double> samples) {
  final values = [...samples]..sort();
  return (values[(values.length - 1) ~/ 2] + values[values.length ~/ 2]) / 2;
}

String _perCall(double nanos) =>
    nanos < 1000 ? '${nanos.toStringAsFixed(3)} ns' : formatTime(nanos / 1000);

void _compare(List<String> binaries, String entry, String input) {
  final times = [<double>[], <double>[]];
  final changes = <double>[], noise = <double>[];
  String? checksum;
  double sample(int version) {
    final fields = _run(binaries[version], [input]).split(' ');
    checksum ??= fields.last;
    if (fields.last != checksum) throw StateError('$entry/$input checksum');
    return double.parse(fields.first);
  }

  for (var round = 0; round < 16; ++round) {
    // The first pair compares A/B. The other two runs compare A/A.
    final order = round.isEven ? [0, 1, 2, 3] : [3, 2, 1, 0];
    final ns = List.filled(4, 0.0);
    for (final slot in order) {
      ns[slot] = sample(slot == 1 ? 1 : 0);
    }
    times[0].add(ns[0]);
    times[1].add(ns[1]);
    changes.add(100 * (ns[1] / ns[0] - 1));
    noise.add((100 * (ns[3] / ns[2] - 1)).abs());
  }
  String percent(double value) => '${value.toStringAsFixed(1)}%';
  final sorted = [...changes]..sort();
  final middle = sorted.length ~/ 2;
  final iqr = [sorted.sublist(0, middle), sorted.sublist(middle)];
  print(
    '| $entry | $input | ${_perCall(_median(times[0]))} | '
    '${_perCall(_median(times[1]))} | ${percent(_median(changes))} | '
    '${iqr.map((half) => percent(_median(half))).join(' … ')} | '
    '${percent(_median(noise))} |',
  );
}

void main(List<String> args) {
  if (args.length != 2) {
    stderr.writeln(
      'Usage: dart run bench/native/integer_steps.dart '
      '<baseline/integer_steps.o> <candidate/integer_steps.o>',
    );
    exitCode = 64;
    return;
  }
  final source = Platform.script.resolve('integer_steps.c').toFilePath();
  final objects = args.map((p) => File(p).absolute).toList();
  final work = Directory.systemTemp.createTempSync('integer-steps-');
  try {
    final host = '${work.path}/host.o';
    final binaries = [
      '${work.path}/baseline/caller',
      '${work.path}/candidate/caller',
    ];
    for (final path in binaries) {
      File(path).parent.createSync();
    }
    print(
      '| Entry | Inputs | Baseline | Candidate | Paired change | '
      'Middle 50% | A/A absolute change |',
    );
    print('| --- | --- | ---: | ---: | ---: | ---: | ---: |');
    for (final entry in ['step', 'callStep']) {
      _run('clang', [
        '-O2',
        '-DENTRY=$entry',
        '-I${objects.first.parent.path}',
        '-c',
        source,
        '-o',
        host,
      ]);
      for (final (i, object) in objects.indexed) {
        _run('clang', [
          host,
          object.path,
          '-Wl,-dead_strip',
          '-o',
          binaries[i],
        ]);
      }
      for (final input in ['chain', 'eight']) {
        _compare(binaries, entry, input);
      }
    }
  } finally {
    work.deleteSync(recursive: true);
  }
}
