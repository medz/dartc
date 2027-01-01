import 'dart:ffi';
import 'dart:isolate';

import 'dartc:memory';
import 'dartc:thread';

/// Keeps an error in memory that each thread of C has for itself.
@Native<Double Function(IntPtr, IntPtr)>(
  assetId: 'system',
  symbol: 'strtod',
  isLeaf: true,
)
external double _parse(int text, int end);

/// The text has 400 digits, which are more than a double takes.
void _call(int at) {
  final text = Address(at);
  for (var i = 0; i < 400; i++) {
    (text + i).int8 = 0x39;
  }
  (text + 400).int8 = 0;
  final large = _parse(at, 0);
  (text + 2).int8 = 0;
  text.float64 = large.isInfinite ? _parse(at, 0) : 0;
}

double _started() {
  final text = Address.allocate(408);
  Thread.start(_call, text.value).join();
  final value = text.float64;
  text.free();
  return value;
}

Future<void> main() async {
  print(_started());
  print(await Future.wait([for (var i = 0; i < 8; i++) Isolate.run(_started)]));
}
