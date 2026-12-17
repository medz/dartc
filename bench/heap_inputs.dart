import 'dart:io';

String relocatedInput(File entry) => entry.readAsStringSync().replaceAllMapped(
  RegExp("import '(?!dart:)([^']+)'"),
  (m) => "import '${entry.uri.resolve(m[1]!)}'",
);

// Only long inputs replace the final print with a sum. Leave every
// intermediate observation, including callback errors, in place.
String repeatedOperation(String name, File entry, int n) {
  final (seed, expression) = switch (name) {
    'properties' => ('Key(3)', 'Key(i + 3)'),
    'callback' => ('args.length + 10', '10 + (i & 7)'),
    'events' => ('args.length == 1 ? 60000000 : 6', '6 + (i & 7)'),
    _ => throw ArgumentError.value(name),
  };
  final code = relocatedInput(entry);
  final main = RegExp(r'void main\(.*\) \{').allMatches(code).single;
  final sample = code.substring(main.end);
  final result = RegExp(r'  print\((.*)\);\n\}\s*$').allMatches(sample).single;
  final body = '${sample.substring(0, result.start)}  return ${result[1]};';
  final at = seed.allMatches(body).single.start;
  return '''
${code.substring(0, main.start)}int exercise(int i) {${body.replaceRange(at, at + seed.length, expression)}
}

void main() {
  var value = 0;
  for (var i = 0; i < $n; i++) {
    value += exercise(i);
  }
  print(value);
}
''';
}
