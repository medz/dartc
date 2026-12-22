import 'dart:core';
import 'dart:math';

import 'package:dartc_libraries/core/core.dart';
import 'package:dartc_libraries/primitives.dart';
import 'package:test/test.dart';

const _least = -0x8000000000000000;

final _random = Random(1);

int _word() => _random.nextInt(1 << 32) << 32 | _random.nextInt(1 << 32);

/// The doubles that conversions get wrong first: ends of ranges, powers of
/// two and ten with their neighbours, and any encoding.
Iterable<double> _doubles() sync* {
  yield* const [0, 5e-324, 2.2250738585072014e-308, 1.7976931348623157e308];
  yield* const [2.225073858507201e-308, 1e16, 1e21, 1e-6, 1e-7];
  for (var biased = 0; biased < 2047; biased++) {
    for (final fraction in [0, 1, 0xfffffffffffff]) {
      yield doubleFromBits(biased << 52 | fraction);
    }
  }
  for (var exponent = -324; exponent < 309; exponent++) {
    final power = double.parse('1e$exponent');
    yield power;
    yield doubleFromBits(doubleBits(power) + 1);
  }
  for (var i = 0; i < 100000; i++) {
    final value = doubleFromBits(_word());
    if (value.isFinite) yield value;
    yield _random.nextInt(1000000) / 1000;
  }
}

/// The integers with `mantissa * 2^exponent` equal to `|value|`.
(int, int) _decode(double value) {
  final bits = doubleBits(value), biased = bits >>> 52 & 0x7ff;
  final fraction = bits & 0xfffffffffffff;
  return biased == 0 ? (fraction, -1074) : (fraction | 1 << 52, biased - 1075);
}

/// [text] as the fraction `numerator / denominator`.
(BigInt, BigInt) _exactly(String text) {
  final [mantissa, exponent] = '${text}e0'.split('e').take(2).toList();
  final [whole, fraction] = '$mantissa.'.split('.').take(2).toList();
  final power = int.parse(exponent) - fraction.length;
  final digits = BigInt.parse('$whole$fraction');
  final ten = BigInt.from(10);
  return power < 0
      ? (digits, ten.pow(-power))
      : (digits * ten.pow(power), BigInt.one);
}

String _unsigned(String text) =>
    text.startsWith('-') ? text.substring(1) : text;

/// Whether [text] is within half a unit of its last of [places] decimal places
/// from the exact value of [value].
bool _isNearest(double value, String text, int places) {
  final (mantissa, exponent) = _decode(value);
  final (numerator, denominator) = _exactly(_unsigned(text));
  // Scale everything by 2^1075 * 10^400, where all parts are integers.
  final ten = BigInt.from(10);
  final scale = ten.pow(400);
  final exact = (BigInt.from(mantissa) << exponent + 1075) * scale;
  final shown = (numerator << 1075) * scale ~/ denominator;
  final half = (scale << 1074) * ten.pow(400) ~/ ten.pow(400 + places);
  return (exact - shown).abs() <= half;
}

void _checkDoubles() {
  for (final value in _doubles()) {
    final text = doubleText(value);
    // Reading the text back gives the number, and no shorter text does.
    assert(identical(parseDouble(text), value), text);
    assert(identical(double.parse(text), value), text);
    assert(text == '$value', '$text is not $value');
    assert(doubleExponentialText(value, null) == value.toStringAsExponential());
  }
  assert(doubleText(double.nan) == 'NaN');
  assert(doubleText(double.infinity) == 'Infinity');
  assert(doubleText(double.negativeInfinity) == '-Infinity');
  assert(doubleText(-0.0) == '-0.0');
  assert(doubleText(0.000001) == '0.000001');
  assert(doubleText(111111111111111111111.0) == '111111111111111110000.0');
}

void _checkRounded() {
  assert(doubleFixedText(4321.12345678, 5) == '4321.12346');
  assert(doubleFixedText(1, 3) == '1.000');
  assert(doubleFixedText(5.25, 0) == '5');
  assert(doubleFixedText(1e21, 2) == '1e+21');
  assert(doubleFixedText(0.001, 2) == '0.00');
  assert(doubleExponentialText(123456, 3) == '1.235e+5');
  assert(doubleExponentialText(123, 0) == '1e+2');
  assert(doubleExponentialText(1, null) == '1e+0');
  assert(doublePrecisionText(1, 2) == '1.0');
  assert(doublePrecisionText(1234567, 3) == '1.23e+6');
  assert(doublePrecisionText(1234567, 9) == '1234567.00');
  assert(
    doublePrecisionText(12345678901234567890.0, 20) == '12345678901234567168',
  );
  assert(doublePrecisionText(0.00000012345, 15) == '1.23450000000000e-7');
  assert(doublePrecisionText(0.0000012345, 15) == '0.00000123450000000000');
  // Half way there are two nearest texts, and this one is away from zero.
  assert(doubleFixedText(0.5, 0) == '1');
  assert(doubleFixedText(-2.5, 0) == '-3');
  assert(doubleFixedText(0.125, 2) == '0.13');
  assert(doublePrecisionText(2.5e-7, 1) == '2e-7');
  var count = 0;
  for (final value in _doubles()) {
    if (++count % 40 != 0) continue;
    final digits = count % 21;
    if (value.abs() < 1e21) {
      final text = doubleFixedText(value, digits);
      assert(_isNearest(value, text, digits), '$value $digits $text');
      assert(text.length - text.indexOf('.') - 1 == digits || digits == 0);
    }
    if (value == 0) continue;
    final text = doubleExponentialText(value, digits);
    final exponent = int.parse(text.substring(text.indexOf('e') + 1));
    assert(_isNearest(value, text, digits - exponent), '$value $text');
    final mantissa = _unsigned(text).split('e').first;
    assert(mantissa.length == (digits == 0 ? 1 : digits + 2), text);
    assert(mantissa[0] != '0', text);
  }
}

void _checkParsedDoubles() {
  for (final text in const [
    '3.14', '  3.14 \xA0', '0.', '.0', '-1.e3', '1234E+7', '+.12e-9', //
    '-NaN', 'Infinity', '-Infinity', '1e400', '-1e-400', '1e99999999999999',
    '0e99999999999999999999', '9007199254740993', '2.4703282292062327e-324',
    '2.4703282292062328e-324', '1.7976931348623158e308',
    '1.7976931348623159e308', '00000000000000000000001.5',
    '0.000000000000000000000000000000000000000000001e44',
  ]) {
    assert('${parseDouble(text)}' == '${double.parse(text)}', text);
  }
  for (final text in const [
    '', ' ', '.', 'e5', '1e', '1e+', '0x10', '1 2', '--1', '1.2.3', 'nan', //
    'Infinit', '+', '1f', '١',
  ]) {
    assert(parseDouble(text) == null, text);
  }
  // Half way between two doubles, just above and just below.
  for (final value in _doubles().take(8000)) {
    if (value == 0 || value.abs() == double.maxFinite) continue;
    final (mantissa, exponent) = _decode(value);
    final five = BigInt.from(5), half = BigInt.from(2 * mantissa + 1);
    final power = exponent - 1;
    final digits = power < 0 ? half * five.pow(-power) : half << power;
    final tail = 'e${power < 0 ? power : 0}';
    final up = parseDouble('$digits.0000000000001$tail')!;
    final down = parseDouble('${digits - BigInt.one}.9999$tail')!;
    final even = parseDouble('$digits$tail')!;
    assert(doubleBits(down) == doubleBits(value) & ~_least);
    assert(doubleBits(up) == doubleBits(down) + 1);
    assert(identical(even, mantissa.isEven ? down : up));
  }
}

void _checkInts() {
  final values = [
    0, 9, 10, 99, 100, -1, -9, -10, 0x7fffffffffffffff, _least, //
    for (var i = 0, power = 1; i < 19; i++, power *= 10) ...[
      power, power - 1, -power, 1 - power, //
    ],
    for (var i = 0; i < 64; i++) ...[1 << i, (1 << i) - 1, -(1 << i)],
    for (var i = 0; i < 20000; i++) _word() >> _random.nextInt(64),
  ];
  for (final value in values) {
    assert(intText(value) == '$value', '$value');
    assert(parseInt('$value', null) == value);
    final radix = 2 + (value & 0xffff) % 35;
    final text = intRadixText(value, radix);
    assert(text == value.toRadixString(radix));
    assert(parseInt(text, radix) == value);
    assert(parseInt(text.toUpperCase(), radix) == value);
  }
  for (final (text, value) in const [
    ('9223372036854775808', null), ('-9223372036854775809', null), //
    ('92233720368547758070', null), ('0xFFFFFFFFFFFFFFFF', -1),
    ('0x10000000000000000', null), ('-0x1', -1), ('0Xff', 255), ('0x', null),
    ('+1', 1), (' 12\n', 12), ('', null), ('-', null), ('1a', null),
    ('1_000', null), ('1.0', null),
  ]) {
    assert(parseInt(text, null) == value, text);
  }
  assert(parseInt('y1', 35) == 1191 && parseInt('z1', 35) == null);
}

void main() {
  test('an int and its text agree', _checkInts);
  test('a double has the shortest text that gives it back', _checkDoubles);
  test('a chosen number of digits is the nearest', _checkRounded);
  test('text gives the nearest double', _checkParsedDoubles);
}
