import 'dartc:memory';
import 'dartc:thread';

void _divide(int at) {
  final value = Address(at);
  value.int64 = 100 ~/ value.int64;
}

void _tell(int at) {
  if (Address(at).int64 == 0) throw 'nothing here';
}

void _check(int at) => _nested(Address(at).int64);

void _nested(int n) {
  if (n == 0) throw StateError('not ready');
}

void _convert(int at) {
  Address(at).int64 = (Address(at).float64 / 0).toInt();
}

int _depth(int n) => n < 0 ? n : _depth(n + 1) ^ _depth(n + 2) * 3;

void _descend(int at) {
  Address(at).int64 = _depth(1);
}

void main(List<String> arguments) {
  final at = Address.allocate(8)..int64 = 0;
  final body = arguments.single;
  if (body == 'divide') Thread.start(_divide, at.value).join();
  if (body == 'tell') Thread.start(_tell, at.value).join();
  if (body == 'check') Thread.start(_check, at.value).join();
  if (body == 'convert') Thread.start(_convert, at.value).join();
  if (body == 'descend') Thread.start(_descend, at.value).join();
  print('still here');
}
