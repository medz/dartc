import 'dart:isolate';

/// Texts of one unit, each asked for many times and kept while the heap is
/// collected.
void main() async {
  final units = [0x00, 0x41, 0x7f, 0x80, 0xff, 0x100, 0xd834, 0xffff];
  final text = String.fromCharCodes(units);
  final first = [for (var i = 0; i < text.length; i++) text[i]];
  for (var round = 0; round < 20; round++) {
    for (var i = 0; i < text.length; i++) {
      check(text[i] == first[i]);
      check(text[i] == String.fromCharCode(units[i]));
      check(text[i].length == 1 && text[i].codeUnitAt(0) == units[i]);
      check(text[i].hashCode == first[i].hashCode);
    }
  }
  check('$text'.split('').join() == text);
  print(await Isolate.run(() => [for (var i = 0; i < 3; i++) 'abc'[i]].join()));
  print(first.map((unit) => unit.codeUnitAt(0)).join(','));
}

void check(bool holds) {
  if (!holds) throw StateError('wrong text');
}
