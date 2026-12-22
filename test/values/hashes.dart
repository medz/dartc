/// Equal strings have equal hash codes, whether they are constants or made
/// when the program runs, and each keeps its own. The argument count moves
/// the first size.
const texts = [
  '',
  'a',
  'ø',
  '水',
  'abcdefg',
  'abcdefgh',
  'abcdefghi',
  '水abc',
  '水abcd',
  'abcdefghijklmnopqrstuvwxyz',
  '水abcdefghijklmnopqrstuvwxyz',
];

String copied(String text) =>
    String.fromCharCodes([for (final unit in text.codeUnits) unit]);

void main(List<String> args) {
  var equal = 0;
  for (var i = args.length; i < texts.length; i++) {
    final text = texts[i], copy = copied(text);
    final found = {text: i}[copy];
    if (copy.hashCode == text.hashCode &&
        copy.hashCode == copy.hashCode &&
        found == i) {
      equal++;
    }
  }
  print(equal);
  print({for (final text in texts) text.hashCode}.length);
}
