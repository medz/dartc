part of 'formal.dart';

final _argumentInputs = [
  '',
  '+',
  '-',
  '0',
  '0X',
  '-0x',
  '0xG',
  '+9',
  '0007',
  '-7x',
  '0x0123aBCDEF',
  '-0Xf',
  '9223372036854775807',
  '9223372036854775808',
  '-9223372036854775808',
  '-9223372036854775809',
  '0xffffffffffffffff',
  '0x8000000000000000',
  '-0xffffffffffffffff',
  '0x10000000000000000',
  '18446744073709551615',
  '00000000000000000000123456789',
  for (final byte in [
    1,
    32,
    47,
    48,
    57,
    58,
    64,
    65,
    70,
    71,
    96,
    97,
    102,
    103,
    127,
    255,
  ])
    '0x1${String.fromCharCode(byte)}',
];

/// Run the actual command services on a vector with distinct pointers.
/// Only the selected argument may supply digits. Record every load so a
/// second read after a sign or a truncated prefix cannot escape unnoticed.
int _commandArguments(List<String> lines) {
  const vector = 1 << 20, pointers = vector + 128;
  const first = vector + 256, out = vector + 2048, before = 765;
  final m = _HeapTrace(4, true);
  m.code[argumentAt] = readArgument();
  final parser = parseCommandInteger();
  _checkParseLoop(lines, parser);
  m.code[parseArgument] = parser;
  const count = 4;
  m.store(vector, count);
  m.store(vector + 8, pointers);
  for (var i = 0; i < count; i++) {
    m.store(pointers + 8 * i, first + 128 * i);
  }
  var n = 0;
  for (final input in _argumentInputs) {
    final index = n++ % count, base = first + 128 * index;
    final argv = [
      for (var i = 0; i < count; i++) i == index ? input.codeUnits : <int>[],
    ];
    for (final (i, b) in [...input.codeUnits, 0].indexed) {
      m.store(base + i, b, 1);
    }
    m.store(out, before);
    final address = m.call(argumentAt, [vector, index]);
    final reads = <int>[], writes = <int>[];
    m.observeLoad = (_, p) => reads.add(p);
    m.observeStore = writes.add;
    final ok = m.call(parseArgument, [address, out]);
    m.observeLoad = null;
    m.observeStore = null;
    if (ok == 0 ? writes.isNotEmpty : writes.single != out) {
      throw StateError('Invalid parse destination $writes');
    }
    final value = BigInt.from(m.load(out)).toUnsigned(64);
    final end = base + input.length;
    void check(int p, BigInt w, List<int> loads, bool accepts) {
      lines.add(
        'example : command.accepts $argv $index $p $base $end $ok $w $before '
        '$loads = $accepts := by decide +kernel',
      );
    }

    check(address, value, reads, true);
    if (input == '-9223372036854775808') {
      check(address + 128, value, reads, false);
      check(address, value - BigInt.one, reads, false);
      check(address, value, [...reads, end + 1], false);
    }
  }
  return n;
}
