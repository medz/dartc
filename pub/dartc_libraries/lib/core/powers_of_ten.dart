part of 'core.dart';

/// Powers of ten with 128 significant bits, rounded up, from 10^-342 to
/// 10^324. Every 27th power is stored with 192 bits. Multiplying it by one of
/// 27 powers of five leaves an error far below the last bit, so rounding the
/// product up gives the same as rounding the power up. Checked for each power.
(int, int) _powerOfTen(int exponent) {
  final index = exponent + 351, base = index ~/ 27;
  final five = _entryOf(_fives, index - base * 27);
  final low = _entryOf(_powerBases, 3 * base + 2),
      middle = _entryOf(_powerBases, 3 * base + 1);
  final top = _entryOf(_powerBases, 3 * base);
  final low1 = low * five;
  var low2 = middle * five;
  final carry1 = multiplyHigh(low, five);
  low2 += carry1;
  final top1 = top * five;
  final carry2 = multiplyHigh(middle, five) + _carried(low2, carry1);
  var second = top1 + carry2;
  var first = multiplyHigh(top, five) + _carried(second, carry2);
  if (first >= 0) {
    first = first << 1 | second >>> 63;
    second = second << 1 | low2 >>> 63;
    low2 <<= 1;
  }
  if (low1 | low2 != 0 && ++second == 0) first++;
  return (first, second);
}

/// One if [sum], which adds [term] to another word, went over 64 bits.
int _carried(int sum, int term) => sum ^ _signBit < term ^ _signBit ? 1 : 0;

const _signBit = -0x8000000000000000;

/// The greatest `n` with `2^n <= 10^exponent`.
int _binaryExponent(int exponent) => exponent * 1741647 >> 19;

const _powerBases = <int>[
  -0x7fb65b53f3a7ee52,
  0x205b896d777d6278,
  -0x53d9e160aebebcf4,
  -0x30bd76b5a231ca16,
  0x52064cac828675b9,
  0x475f2b7d7df1ad7b,
  -0x5893a7dcc712d9df,
  -0x50d50d47f5090db2,
  0x657c8f4d43323a37,
  -0x78c1b08a1dddb198,
  0x5a7744a6e804a291,
  -0x33ca122030f66928,
  -0x2580a40a6f6997b8,
  -0x50c65b8aaf957662,
  -0x5cfd6b33d6cb199d,
  -0x4f7fc6d33bcb6214,
  -0x427286b26955304d,
  -0x1ec5a379509bbe7,
  -0x716c799d77d50ac2,
  0x547eb47b7282ee9c,
  0x41b0230e1421487e,
  -0x19a7d64cfb94f506,
  0xcb4a5a3112a5112,
  -0x5c4a9e4e34df7c69,
  -0x45ede5b9af1b2215,
  -0x6d0cb29d9e931bed,
  0x21a0183e10583cd4,
  -0x69b17a736e45d9ab,
  0x3a6a07f8d510f86f,
  -0x16f7d0da163a1613,
  -0xd2a986f54be3d5e,
  -0x51d8d66bdc0463d,
  0x3695dad7e8858902,
  -0x3bd72fa55b8ae1b4,
  -0x55681eb3c3d9477a,
  -0x697bd236acdc0a57,
  -0x618b2e486e1f81b8,
  0x775ea264cf55347d,
  -0x35b60e3faedf3638,
  -0x8000000000000000,
  0x0,
  0x0,
  -0x313470d80bdff0c6,
  0x0,
  0x0,
  -0x58f3c3bf59b193af,
  -0x666f6f49a09826dc,
  0x0,
  -0x790f53664b172503,
  0x69a028bb3ded71a3,
  -0x20606ea9d83fb1d8,
  -0x25fe119be58f7217,
  -0x17f190b7df336b6b,
  -0x28b4552fc43e272c,
  -0x4fe518ba4efe161c,
  0x5ec05dcff72e7f8f,
  -0x3fb386001cdbcfe0,
  -0x71be521604143d83,
  0x14588f13be847307,
  0x23bd6a2059c002f6,
  -0x1a2c10d7d5dbd17f,
  -0x70e9973757925a06,
  -0xf4a330ae8913383,
  -0x4658b5f9c831d11f,
  0x6d953e2bd7173692,
  -0x77104ffc853f7421,
  -0x6a07c2f5e0496327,
  0x4abdaf101564f98e,
  0xd5a4af7b3a98e48,
  -0xdb5fe58c30d2331,
  -0x439cc4c698c37314,
  0x3d9c44cd2f36917d,
  -0x3c47ca7ef617b0f9,
  0xa862f80ec4700c8,
  0x2606ea01029dc38,
  -0x61e6246d4b1ce457,
  0x6c07a2c26a8346d1,
  0x4944d9f52cd0dec3,
];

const _fives = <int>[
  -0x8000000000000000,
  -0x6000000000000000,
  -0x3800000000000000,
  -0x600000000000000,
  -0x63c0000000000000,
  -0x3cb0000000000000,
  -0xbdc000000000000,
  -0x6769800000000000,
  -0x4143e00000000000,
  -0x1194d80000000000,
  -0x6afd070000000000,
  -0x45bc48c000000000,
  -0x172b5af000000000,
  -0x6e7b18d600000000,
  -0x4a19df0b80000000,
  -0x1ca056ce60000000,
  -0x71e43640fc000000,
  -0x4e5d43d13b000000,
  -0x21f494c589c00000,
  -0x7538dcfb76180000,
  -0x5287143a539e0000,
  -0x2728d948e8858000,
  -0x787987cd91537000,
  -0x5697e9c0f5a84c00,
  -0x2c3de43133125f00,
  -0x7ba6ae9ebfeb7b60,
  -0x5a905a466fe65a38,
];
