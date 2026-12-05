import 'dart:io';

import 'package:dart_style/dart_style.dart';

/// Formats the official sources of some libraries, as `dart format` does.
void main() {
  final formatter = DartFormatter(
    languageVersion: DartFormatter.latestLanguageVersion,
  );
  var files = 0, lines = 0;
  for (final library in ['async', 'collection', 'convert', 'core']) {
    final paths = [
      for (final entity in Directory('src/sdk/std/lib/$library').listSync())
        if (entity.path.endsWith('.dart')) entity.path,
    ]..sort();
    for (final path in paths) {
      final formatted = formatter.format(File(path).readAsStringSync());
      files++;
      lines += '\n'.allMatches(formatted).length;
    }
  }
  print('$files files, $lines lines');
}
