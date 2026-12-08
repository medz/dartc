import 'dart:io';

import 'package:dart_style/dart_style.dart';

void main(List<String> arguments) {
  final input = Directory(arguments[0]);
  final expected = Directory(arguments[1])..createSync();
  final formatter = DartFormatter(
    languageVersion: DartFormatter.latestLanguageVersion,
    pageWidth: 80,
    lineEnding: '\n',
  );
  for (final file in input.listSync().whereType<File>()) {
    final bytes = formatter.format(file.readAsStringSync());
    File.fromUri(expected.uri.resolve(file.uri.pathSegments.last))
        .writeAsStringSync(bytes);
  }
}
