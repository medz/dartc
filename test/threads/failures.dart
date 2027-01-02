import 'dart:ffi';

import 'dartc:memory';
import 'dartc:thread';

void _divide(int at) {
  final value = Pointer<Int64>.fromAddress(at);
  value.value = 100 ~/ value.value;
}

void _tell(int at) {
  if (Pointer<Int64>.fromAddress(at).value == 0) throw 'nothing here';
}

void _check(int at) => _nested(Pointer<Int64>.fromAddress(at).value);

void _nested(int n) {
  if (n == 0) throw StateError('not ready');
}

void _convert(int at) {
  Pointer<Int64>.fromAddress(at)
      .value = (Pointer<Double>.fromAddress(at).value / 0)
      .toInt();
}

int _depth(int n) => n < 0 ? n : _depth(n + 1) ^ _depth(n + 2) * 3;

void _descend(int at) {
  Pointer<Int64>.fromAddress(at).value = _depth(1);
}

void main(List<String> arguments) {
  final at = memory<Int64>()..value = 0;
  final body = arguments.single;
  if (body == 'divide') Thread.start(_divide, at.address).join();
  if (body == 'tell') Thread.start(_tell, at.address).join();
  if (body == 'check') Thread.start(_check, at.address).join();
  if (body == 'convert') Thread.start(_convert, at.address).join();
  if (body == 'descend') Thread.start(_descend, at.address).join();
  print('still here');
}
