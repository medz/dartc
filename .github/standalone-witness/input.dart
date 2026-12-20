import 'dart:io';

void main() {
  final line = 'aβ\x00z!9876543210' * 8192;
  final short = 'small\x00line';
  final source = File('input.dart');
  String literal(String s) => "'${s.replaceAll('\x00', r'\x00')}'";
  source.writeAsStringSync("""
void main(List<String> args) {
  final line = args.length == 1 ? ${literal(line)} : ${literal(short)};
  print(line);
  print(line);
}
""");
  File('long.out').writeAsStringSync('$line\n$line\n');
  File('short.out').writeAsStringSync('$short\n$short\n');
}
