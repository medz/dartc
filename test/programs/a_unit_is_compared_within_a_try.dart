/// Its text needs what texts of one unit are kept in, as the error does that
/// this program prints.
final class Name(final String text) {
  @override
  String toString() => text[text.length - 1];
}

int byCase(String text, int i) {
  try {
    switch (text[i]) {
      case 'n':
        return 1;
      case 's':
        return 2;
    }
    return 0;
  } catch (_) {
    return -1;
  }
}

int byTest(String text, int i) {
  try {
    if (text[i] == 'n') return 1;
    if (text[i] == 's' || text[i] == text[0]) return 2;
    return 0;
  } on RangeError {
    return -1;
  } finally {
    if (i > 9) print('far');
  }
}

String kept(String text, int i) {
  var unit = '?';
  try {
    unit = text[i];
    if (unit == 'n' || unit == 's') return 'found $unit';
  } catch (_) {
    return 'none after $unit';
  }
  return unit;
}

void main(List<String> args) {
  for (final i in [0, 1, 2, 10]) {
    final at = args.length + i;
    print('${byCase('nst', at)} ${byTest('nst', at)} ${kept('nst', at)}');
  }
  try {
    if (args.isEmpty) throw Name('abc');
  } catch (error) {
    print(error);
  }
}
