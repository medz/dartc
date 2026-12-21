void check(bool ok, int failure) {
  if (!ok) throw failure;
}

String keep(int n, int? end) {
  final text = 'A\xff\u0100\u{1D11E}\ud800x\udfff\x00$n';
  check(text.length == 10, 1);
  check(text[2] == '\u0100', 2);
  check(text[3].codeUnitAt(0) == 0xd834, 3);
  check(text.codeUnits[4] == 0xdd1e, 4);
  check(text.substring(3, 5) == '\u{1D11E}', 5);
  check(text.substring(4, 6) == '\udd1e\ud800', 6);
  check(text.substring(8, end).length == 2 - n, 7);
  check(text.substring(text.length).isEmpty, 8);
  check(text.substring(5, 5) == '', 9);
  final latin = text.substring(0, 2);
  check(latin == 'A\xff' && 'A\xff' == latin, 10);
  check(latin != 'A\xfe' && latin != 'A\xff\x00\x00', 11);
  return text.substring(5, 8);
}

int mark(int n) {
  print(n);
  return n;
}

int? unit(String? s) => s?.codeUnitAt(mark(0));

void ranges(String s) {
  try {
    print(s.substring(mark(-1), mark(2)));
  } on RangeError {
    print(1);
  }
  try {
    print(s.substring(2, 1));
  } on ArgumentError {
    print(2);
  }
  try {
    print(s.substring(0, 0x7fffffffffffffff));
  } on RangeError {
    print(3);
  }
  try {
    print(s[-1]);
  } on RangeError {
    print(4);
  }
  try {
    print(s.codeUnitAt(s.length));
  } on RangeError {
    print(5);
  }
  try {
    print(s.codeUnits[0x8000000000000000]);
  } on RangeError {
    print(6);
  }
}

void main(List<String> args) {
  final n = args.length;
  final kept = keep(n, n == 0 ? null : 9);
  final latin = 'a\xe9$n';
  check(latin[1] == '\xe9' && latin.substring(0, 2) == 'a\xe9', 12);
  check(kept == '\ud800x\udfff', 13);
  final units = kept.codeUnits;
  check(units[0] == 0xd800 && units[units.length - 1] == 0xdfff, 14);
  print(unit(n == 0 ? null : kept));
  print(latin.codeUnitAt(latin.length - 1));
  ranges(kept);
}
