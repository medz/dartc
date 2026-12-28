@Tags(['native'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:dartc_command/dartc_command.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

final _checkout = Directory('pub').existsSync()
    ? Directory.current.uri
    : Directory.current.uri.resolve('../../');
final _libraries = StandardLibraries.read(_checkout);
final _source = _checkout
    .resolve('pub/dartc_command/test/split/app.dart')
    .toFilePath();
late Directory _work;

String _program(String name) =>
    '${_work.path}/$name${Platform.isWindows ? '.exe' : ''}';

Future<void> _build(String name, List<String> options) async {
  final output = StringBuffer(), errors = StringBuffer();
  final code = await runCommand(
    ['build', _source, '-o', _program(name), '--split', ...options],
    _libraries,
    output: output,
    errors: errors,
  );
  expect((code, '$output$errors'), (0, ''));
}

/// What the program called [name] prints for these [steps].
Future<List<String>> _run(String name, String steps) async {
  final run = await Process.run(_program(name), steps.split(' '));
  expect((run.exitCode, run.stderr), (0, ''));
  return const LineSplitter().convert(run.stdout as String);
}

File _module(String name, [String program = 'serial']) =>
    File('${_program(program)}.features/$name');

void main() {
  setUpAll(() async {
    _work = Directory.systemTemp.createTempSync('dartc-split-');
    await _build('serial', const ['--threads=1']);
    await _build('parallel', const []);
  });
  tearDownAll(() => _work.deleteSync(recursive: true));

  for (final name in ['serial', 'parallel']) {
    test('features share a program that is $name', () async {
      final used =
          'early editor edit viewer view throw edit collect sum '
          'isolates viewer';
      expect(await _run(name, used), [
        'started',
        'not loaded, 0 steps',
        'editor loaded',
        '[1: step 0]',
        'step 0',
        'viewer loaded',
        '49 false square 7',
        '[49: square 7] [3: circle 1]',
        'true',
        'origin at the int 0',
        'corner at the double 0.5',
        'true',
        'from the start',
        'true',
        'No square of -1',
        '[2: step 1]',
        'step 0, step 1',
        '1710000000',
        '${_mix(1) ^ _mix(2)}',
        '[171000000, 342000000, 513000000, 684000000]',
        'viewer loaded',
      ]);
    });
  }

  test('the manifest tells what each feature needs', () {
    final manifest =
        jsonDecode(_module('manifest.json').readAsStringSync()) as Map;
    expect(manifest['features'], {
      'editor': ['editor', 'shared.1'],
      'viewer': ['viewer', 'shared.1'],
    });
    expect(
      (manifest['modules'] as Map).map((name, module) {
        return MapEntry(name, (module as Map)['bytes']);
      }),
      {
        for (final name in ['editor', 'viewer', 'shared.1'])
          name: _module(name).lengthSync(),
      },
    );
  });

  test('a program goes on without a module until it arrives', () async {
    const steps = 'editor early viewer +editor editor editor edit';
    final editor = _module('editor'), bytes = editor.readAsBytesSync();
    Link(_program('link')).createSync(_program('serial'));
    for (final wrong in [
      null,
      _module('viewer').readAsBytesSync(),
      _module('editor', 'parallel').readAsBytesSync(),
      bytes.sublist(0, bytes.length - 1),
      const <int>[],
    ]) {
      wrong == null ? editor.deleteSync() : editor.writeAsBytesSync(wrong);
      _module('editor.new').writeAsBytesSync(bytes);
      // The files are beside the program, not beside a link to it.
      expect(
        await _run(wrong == null ? 'link' : 'serial', steps),
        _arrived,
        reason: '${wrong?.length} bytes',
      );
    }
  });
}

/// What the steps print that load a feature before and after it is there.
const _arrived = [
  'started',
  'editor: DeferredLoadException',
  'not loaded, 0 steps',
  'viewer loaded',
  'editor loaded',
  'editor loaded',
  '[1: step 0]',
  'step 0',
];

/// What one part of the feature's sum gives.
int _mix(int x) {
  for (var i = 0; i < 20000000; i++) {
    x = (x ^ (x << 13)) + i;
    x ^= x >>> 7;
  }
  return x;
}
