import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/der.dart';
import 'package:tls/src/failure.dart';

import 'support/vectors.dart';

void main() {
  test('a length has one encoding', _testLengths);
  test('a value stays within the one that holds it', _testNesting);
  test('numbers', _testNumbers);
  test('bits', _testBits);
  test('truth', _testTruth);
  test('times', _testTimes);
}

/// What [read] gives for the value with the hexadecimal digits [text], or
/// null if it is damaged.
Object? _read(String text, Object? Function(DerReader) read) {
  final reader = DerReader(bytesOf(text));
  try {
    final result = read(reader);
    reader.close();
    return result is Uint8List ? hexOf(result) : result;
  } on TlsFailure {
    return null;
  }
}

void _testLengths() {
  String? contents(String text) =>
      _read(text, (reader) => reader.value(Tag.octetString)) as String?;
  expect(contents('0400'), '');
  expect(contents('0402abcd'), 'abcd');
  expect(contents('048180${'00' * 128}'), '00' * 128);
  expect(contents('04820100${'00' * 256}'), '00' * 256);
  for (final (text, why) in [
    ('', 'nothing'),
    ('04', 'no length'),
    ('0401', 'nothing in it'),
    ('0402ab', 'too little in it'),
    ('0500', 'another tag'),
    ('0400ab', 'more behind it'),
    ('04800000', 'an end in place of a length'),
    ('04817f${'00' * 127}', 'a length that fits the first byte'),
    ('0482007f${'00' * 127}', 'a length with a zero in front'),
    ('048200ff${'00' * 255}', 'a length with a zero in front'),
    ('0481', 'a length without its byte'),
    ('0484ffffffff', 'a huge length'),
    ('0485000000000100', 'a length of five bytes'),
    ('04ff', 'a reserved length'),
  ]) {
    expect(contents(text), isNull, reason: why);
  }
  expect(_read('1f040100', (reader) => reader.element()), isNull);
}

void _testNesting() {
  expect(
    _read('3003040200', (reader) => reader.read(Tag.sequence).value(4)),
    isNull,
  );
}

void _testNumbers() {
  Object? number(String text) => _read(text, (reader) => reader.positive());
  expect(number('020101'), '01');
  expect(number('02020080'), '80');
  for (final wrong in ['0200', '020100', '020180', '0202007f', '0202ff80']) {
    expect(number(wrong), isNull, reason: wrong);
  }
  expect(_read('020180', (reader) => reader.integer()), '80');
  Object? count(String text) => _read(text, (reader) => reader.count(255));
  expect(count('020100'), 0);
  expect(count('020105'), 5);
  expect(count('0209007fffffffffffffff'), isNull);
  expect(count('02087fffffffffffffff'), 255);
  expect(count('0214${'7f' * 20}'), 255);
  expect(count('0201ff'), isNull);
}

void _testBits() {
  Object? flags(String text) => _read(text, (reader) => reader.flags());
  expect(flags('03020780'), 0x8000);
  expect(flags('0303070680'), 0x680);
  expect(flags('03020080'), 0x8000);
  expect(flags('030100'), 0);
  for (final wrong in ['0300', '030101', '03020781', '03020880']) {
    expect(flags(wrong), isNull, reason: wrong);
  }
  expect(_read('030200ab', (reader) => reader.bits()), 'ab');
  expect(_read('030204a0', (reader) => reader.bits()), isNull);
}

void _testTruth() {
  Object? truth(String text) => _read(text, (reader) => reader.boolean());
  expect(truth('0101ff'), true);
  expect(truth('010100'), false);
  expect(truth(''), false);
  for (final wrong in ['010101', '0100', '0102ffff']) {
    expect(truth(wrong), isNull, reason: wrong);
  }
}

void _testTimes() {
  Object? time(int tag, String text) => _read(
    hexOf([tag, text.length, ...ascii.encode(text)]),
    (reader) => reader.time(),
  );
  int seconds(int year, [int month = 1, int day = 1, int hour = 0]) =>
      DateTime.utc(year, month, day, hour).millisecondsSinceEpoch ~/ 1000;
  expect(time(Tag.utcTime, '700101000000Z'), 0);
  expect(time(Tag.utcTime, '491231230000Z'), seconds(2049, 12, 31, 23));
  expect(time(Tag.utcTime, '500101000000Z'), seconds(1950));
  expect(time(Tag.utcTime, '240229000000Z'), seconds(2024, 2, 29));
  expect(time(Tag.generalizedTime, '20260101000000Z'), seconds(2026));
  // Each day of 400 years, and the first that a month does not have.
  for (
    var day = DateTime.utc(1899, 12, 31);
    day.year < 2301;
    day = day.add(const Duration(days: 1))
  ) {
    String digits(int number) =>
        '${day.year}${'${day.month}'.padLeft(2, '0')}${'$number'.padLeft(2, '0')}';
    final text = '${digits(day.day)}000000Z';
    expect(time(Tag.generalizedTime, text), day.millisecondsSinceEpoch ~/ 1000);
    if (day.add(const Duration(days: 1)).day == 1) {
      final next = '${digits(day.day + 1)}000000Z';
      expect(time(Tag.generalizedTime, next), isNull, reason: next);
    }
  }
  expect(time(Tag.generalizedTime, '99991231235959Z'), 253402300799);
  for (final wrong in [
    '2601010000Z',
    '260101000000',
    '260101000000+0000',
    '26010100000 Z',
    '260001000000Z',
    '261301000000Z',
    '260100000000Z',
    '260230000000Z',
    '260101240000Z',
    '260101006000Z',
    '260101000060Z',
  ]) {
    expect(time(Tag.utcTime, wrong), isNull, reason: wrong);
  }
  expect(time(Tag.generalizedTime, '20260101000000.5Z'), isNull);
  expect(time(Tag.generalizedTime, '260101000000Z'), isNull);
}
