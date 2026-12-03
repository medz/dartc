import 'package:dartc_compiler/lower.dart';
import 'package:dartc_compiler/optimize.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';

void main() {
  test('native port adapters and C messages depend on their entries', () async {
    for (final (entry, hasMessages) in [
      (null, false),
      ('newNativePort', false),
      ('postCObject', true),
    ]) {
      final module = await translate('''
${entry == null ? '' : "import 'dart:ffi';"}
import 'dart:isolate';

Future<void> main() async {
  ${entry == null ? '' : 'print(NativeApi.$entry.address);'}
  print(await Isolate.run(() => 42));
}
''');
      expect(module.hasNativeMessageEntry, hasMessages);
      final optimized = optimizeProgram(module);
      final functions = optimized.functions.map((f) => f.name).toSet();
      for (final name in [
        '_decodeFromC',
        '_freeFromC',
        '_sendToNative',
        '_checkForC',
      ]) {
        expect(functions.contains(name), hasMessages, reason: name);
      }
      final lowered = lowerProgram(optimized);
      expect(lowered.data.map((item) => item.name), contains('.nativePorts'));
      expect(lowered.entries.containsKey('.Dart_NewNativePort'), entry != null);
    }
  });
}
