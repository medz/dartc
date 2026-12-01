import 'dart:convert';

bool quotesLikeJson() {
  const units = [
    0,
    8,
    9,
    10,
    12,
    13,
    31,
    32,
    34,
    92,
    127,
    255,
    0xd7ff,
    0xd800,
    0xdbff,
    0xdc00,
    0xdfff,
    0xe000,
    0xffff,
  ];
  // A space keeps surrogates in different pairs from combining.
  final text = String.fromCharCodes([
    for (final a in units)
      for (final b in units) ...[a, b, 32],
  ]);
  return Error.safeToString(text) == jsonEncode(text);
}

void main() {
  print(Error.safeToString('')); // expect: "\"\""
  print(Error.safeToString('"\\ café/雪😀')); // expect: "\"\\\"\\\\ café/雪😀\""
  print(Error.safeToString(String.fromCharCodes(List.generate(32, (i) => i))));
  // expect: "\"\\u0000\\u0001\\u0002\\u0003\\u0004\\u0005\\u0006\\u0007\\b\\t\\n\\u000b\\f\\r\\u000e\\u000f\\u0010\\u0011\\u0012\\u0013\\u0014\\u0015\\u0016\\u0017\\u0018\\u0019\\u001a\\u001b\\u001c\\u001d\\u001e\\u001f\""
  print(
    Error.safeToString('\udfff\ud800\ud800\udc00\udfff\udabc'),
  ); // expect: "\"\\udfff\\ud800𐀀\\udfff\\udabc\""
  print(quotesLikeJson()); // expect: true
}
