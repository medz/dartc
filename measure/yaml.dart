import 'dart:io';
import 'package:yaml/yaml.dart';

int walk(Object? node) => switch (node) {
  Map() => node.entries.fold(1, (n, e) => n + walk(e.key) + walk(e.value)),
  List() => node.fold(1, (n, e) => n + walk(e)),
  _ => 1,
};

void main(List<String> args) {
  final text = File(args[0]).readAsStringSync();
  var total = 0;
  for (var i = 0; i < int.parse(args[1]); i++) {
    total += walk(loadYaml(text));
  }
  print(total);
}
