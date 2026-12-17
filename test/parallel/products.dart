import 'serial.dart' show read;

void main(List<String> args) {
  final n = args.length == 1 ? 60000000 : 1000000;
  print(read(n) + read(n));
}
