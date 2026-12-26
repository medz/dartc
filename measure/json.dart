import 'dart:convert';
import 'dart:io';

void main(List<String> args) {
  final text = File(args[0]).readAsStringSync();
  var total = 0;
  for (var i = 0; i < int.parse(args[1]); i++) {
    final value = jsonDecode(text);
    total += jsonEncode(value).length;
  }
  print(total);
}
