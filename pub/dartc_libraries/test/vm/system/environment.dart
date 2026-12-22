import 'dart:io';

import 'package:dartc_libraries/primitives.dart';
import 'package:dartc_libraries/system/system.dart';
import 'package:test/test.dart';

void main() {
  test('the environment is that of the process', () {
    expect(environment['PATH'], isNotEmpty);
    expect(environment.keys, everyElement(isNot(contains('='))));
  });

  test('a long current directory is read whole', () {
    final before = Directory.current;
    final root = Directory.systemTemp.createTempSync();
    addTearDown(() {
      Directory.current = before;
      root.deleteSync(recursive: true);
    });
    // Longer than the first buffer.
    final deep = Directory('${root.path}/${'d' * 200}/${'e' * 200}')
      ..createSync(recursive: true);
    Directory.current = deep;
    expect(readCurrentDirectory(), deep.resolveSymbolicLinksSync());
  });

  test('random bytes fill a block longer than one request', () {
    final bytes = Bytes(1000);
    expect(fillRandom(bytes), isTrue);
    // A zero word has a chance of 2^-64.
    for (var at = 0; at < 1000; at += 8) {
      expect(bytes.getInt64(at), isNot(0));
    }
  });
}
