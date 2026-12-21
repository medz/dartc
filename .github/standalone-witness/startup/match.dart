import 'dart:io';

void main(List<String> args) {
  final [fragment, program] = args;
  final expected = File(fragment).readAsBytesSync();
  final bytes = File(program).readAsBytesSync();
  final where = [
    for (var i = 0; i <= bytes.length - expected.length; ++i)
      if (expected.indexed.every((p) => bytes[i + p.$1] == p.$2)) i,
  ];
  print(
    '$program contains ${expected.length} checked bytes at ${where.single}',
  );
}
