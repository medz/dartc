import 'dart:io';

import 'package:dartc_driver/dartc_driver.dart';
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

final _checkout = Directory.current.uri.resolve('../../');
final _files = StandardLibraries.read(_checkout).files;
final _source = _checkout.resolve('pub/dartc_runtime/lib/dart/runtime.dart');

void main() {
  test(
    'a function of the runtime keeps no address while it collects',
    () async {
      // What is needed only after the call would be worked out there.
      const move = 'moveBytes(payloadOf(other), payloadOf(array), used);';
      await _refuses({
        '  final other = shift == 0':
            '  final from = payloadOf(array);\n'
            '  if (from == count) return array;\n'
            '  final other = shift == 0',
        move: 'moveBytes(payloadOf(other), from, used);',
      }, 'needs an address after a collection');
    },
  );

  test('a function of the runtime that calls another can collect', () async {
    await _refuses({
      '  if (to < next) return;':
          '  if (to < next) {\n'
          '    final more = growStorage(object, 7, bytes, 8, 0, false);\n'
          '    store64(payloadOf(more), first);\n'
          '    return;\n'
          '  }',
    }, 'needs an address after a collection');
  });

  test('a function of the runtime reads the heap after it collects', () async {
    await _refuses({
      '  final other = shift == 0':
          '  final limit = _Heap(heapState()).limit;\n'
          '  final other = shift == 0',
      '  if (releases) releaseStorage(array);':
          '  if (limit == count) releaseStorage(array);',
    }, 'needs an address after a collection');
  });

  test('a function of the runtime calls only what is part of it', () async {
    await _refuses({
      '  if (to < next) return;': r"  if (to < next) print('$to');",
    }, 'calls ');
  });
}

/// Expects that the runtime with these [changes] does not compile, because one
/// of its functions does [what].
Future<void> _refuses(Map<String, String> changes, String what) async {
  var text = File.fromUri(_source).readAsStringSync();
  changes.forEach((before, after) {
    expect(before.allMatches(text), hasLength(1));
    text = text.replaceFirst(before, after);
  });
  // Next to the other files of the runtime, which it imports.
  final directory = Directory.fromUri(_source.resolve('.')).createTempSync();
  addTearDown(() => directory.deleteSync(recursive: true));
  final changed = File('${directory.path}/runtime.dart')
    ..writeAsStringSync(text.replaceAll("'../src/", "'../../src/"));
  for (final part in [
    'barrier.dart',
    'capacity.dart',
    'chunks.dart',
    'frames.dart',
    'handlers.dart',
    'isolates.dart',
    'libraries.dart',
    'marking.dart',
    'nursery.dart',
    'overflow.dart',
    'program_threads.dart',
    'refill.dart',
    'settling.dart',
    'spans.dart',
    'threads.dart',
    'tracing.dart',
  ]) {
    File.fromUri(_source.resolve(part)).copySync('${directory.path}/$part');
  }
  await expectLater(
    packRuntime(
      StandardLibraries(_files, runtimeSource: changed.path),
      testedChunks: 0,
    ),
    throwsA(
      isA<StateError>().having((e) => e.message, 'message', contains(what)),
    ),
  );
}
