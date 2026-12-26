import 'dart:typed_data';
import 'package:crypto/crypto.dart';

void main(List<String> args) {
  final data = Uint8List(int.parse(args[0]) << 20);
  for (var i = 0; i < data.length; i++) {
    data[i] = (i * 31 + (i >> 8)) & 0xff;
  }
  print(sha256.convert(data));
}
