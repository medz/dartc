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
  final text = Pointer<Int8>.fromAddress(at);
  for (var i = 0; i < 400; i++) {
    text[i] = 0x39;
  }
  text[400] = 0;
  final large = _parse(at, 0);
  text[2] = 0;
  text.cast<Double>().value = large.isInfinite ? _parse(at, 0) : 0;
}

double _started() {
  final text = memory<Double>(51);
  Thread.start(_call, text.address).join();
  final value = text.value;
  memory.free(text);
  return value;
}

Future<void> main() async {
  print(_started());
  print(await Future.wait([for (var i = 0; i < 8; i++) Isolate.run(_started)]));
}
