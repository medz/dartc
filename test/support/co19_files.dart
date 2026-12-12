import 'dart:io';

const co19Root = 'third_party/co19';

enum Mode() {
  pub,
  mixed,
}

/// The names each mode must report, including skipped programs.
List<String> co19Files() {
  final test = RegExp(r'_t\d+\.dart$');
  return [
    for (final area in [
      'Language',
      'LanguageFeatures',
      'LibTest',
      'TypeSystem',
    ])
      for (final file in Directory('$co19Root/$area').listSync(recursive: true))
        if (file is File && test.hasMatch(file.path))
          file.path.substring(co19Root.length + 1),
  ]..sort();
}
