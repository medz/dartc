import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';

import 'package:dartc/interop.dart';

/// Writes one uppercase ASCII letter per input byte, or zero for a nonletter.
@Export<Void Function(Pointer<Uint8>, Uint32, Pointer<Uint8>)>(
  symbol: 'uppercase_batch',
)
void uppercaseBatch(Pointer<Uint8> input, int length, Pointer<Uint8> output) {
  final bytes = [for (var i = 0; i < length; i++) input[i]];
  unawaited(_writeResults(bytes, output));
}

Future<void> _writeResults(List<int> bytes, Pointer<Uint8> output) async {
  final results = await _runWorker(bytes);
  for (var i = 0; i < results.length; i++) {
    output[i] = results[i];
  }
}

// Only Dart bytes, not caller-owned pointers, cross the isolate boundary.
Future<List<int>> _runWorker(List<int> bytes) => Isolate.run(
  () => [
    for (final byte in bytes)
      switch (byte) {
        >= 0x61 && <= 0x7a => byte - 0x20,
        >= 0x41 && <= 0x5a => byte,
        _ => 0,
      },
  ],
);
