/// Compares a split build of split/app.dart with a whole one. See split.md.
///
/// Takes a directory with the two programs `split` and `whole`, and with
/// `control`, which is split/control.c, and its library. Prints medians.
library;

import 'dart:io';

const _runs = 40;

void main(List<String> arguments) {
  final directory = arguments.single;
  final source = '$directory/source.dart';
  _sizes(directory).forEach(print);
  for (final isCold in [false, true]) {
    print(isCold ? 'Files not in memory' : 'Files in memory');
    for (final name in ['split', 'whole', 'control']) {
      final program = '$directory/$name';
      void prepare() {
        if (isCold) _files(directory).forEach(_forget);
      }

      final start = _median(() {
        prepare();
        return _launch(program, const []).time;
      });
      print('  $name: starts in $start us');
      for (final steps in [
        ['read', 'read'],
        if (name != 'control') [source, source],
      ]) {
        final uses = [
          for (var i = 0; i < _runs; i++)
            () {
              prepare();
              return _launch(program, steps).uses;
            }(),
        ];
        for (final (i, use) in ['first', 'second'].indexed) {
          print(
            '    ${steps.first == 'read' ? 'read' : 'format'}, $use use: '
            '${_middle([for (final u in uses) u[i].$1])} us, '
            '${_middle([for (final u in uses) u[i].$2])} KiB',
          );
        }
      }
    }
  }
}

/// How long the process ran, and the time and the memory that each use tells.
({int time, List<(int, int)> uses}) _launch(
  String program,
  List<String> steps,
) {
  final watch = Stopwatch()..start();
  final run = Process.runSync(program, steps);
  final time = watch.elapsedMicroseconds;
  if (run.exitCode != 0) throw StateError('$program: ${run.stderr}');
  return (
    time: time,
    uses: [
      for (final use in RegExp(
        r' in (\d+) us, (\d+) KiB',
      ).allMatches(run.stdout as String))
        (int.parse(use[1]!), int.parse(use[2]!)),
    ],
  );
}

int _median(int Function() measure) =>
    _middle([for (var i = 0; i < _runs; i++) measure()]);

int _middle(List<int> values) => (values..sort())[values.length ~/ 2];

/// Lets the system read [file] again. Linux drops the pages of one file on
/// request. macOS only has a new file, whose signature it also checks again.
void _forget(File file) {
  if (Platform.isLinux) {
    Process.runSync('dd', [
      'of=${file.path}',
      'oflag=nocache',
      'conv=notrunc,fdatasync',
      'count=0',
    ]);
    return;
  }
  final copy = file.copySync('${file.path}.copy');
  copy.renameSync(file.path);
}

/// The files that the programs in [directory] run from.
List<File> _files(String directory) => [
  for (final name in ['split', 'whole', 'control', 'control.so'])
    File('$directory/$name'),
  ..._modules(directory),
];

List<File> _modules(String directory) => [
  for (final file in Directory('$directory/split.features').listSync())
    if (file is File && !file.path.endsWith('.json')) file,
];

List<String> _sizes(String directory) {
  final start = File('$directory/split').lengthSync();
  final rest = {
    for (final file in _modules(directory))
      file.uri.pathSegments.last: file.lengthSync(),
  };
  final all = rest.values.fold(start, (sum, bytes) => sum + bytes);
  return [
    'whole: ${File('$directory/whole').lengthSync()} bytes',
    'split: $start bytes at the start, $all in all',
    for (final MapEntry(key: name, value: bytes) in rest.entries)
      '  $name: $bytes bytes',
  ];
}
