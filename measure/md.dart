import 'dart:io';
import 'package:markdown/markdown.dart';

void main(List<String> args) {
  final text = File(args[0]).readAsStringSync();
  var total = 0;
  for (var i = 0; i < int.parse(args[1]); i++) {
    total += markdownToHtml(text, extensionSet: ExtensionSet.gitHubWeb).length;
  }
  print(total);
}
