import 'dart:convert' show Utf8Codec;
import 'dart:io';

import 'package:dartc_driver/dartc_driver.dart' show Symbolizer;

import 'options.dart';

/// Copies the standard input to [output] with the lines that [given] names the
/// file of, and gives the exit code: 1 if some calls are not in it.
int symbolize(Arguments given, StringSink output, StringSink errors) {
  final Arguments(:sources) = given;
  if (sources.length != 1) {
    throw given.error('Name one file that dartc build -S wrote.');
  }
  final path = sources.single;
  final Symbolizer symbolizer;
  try {
    symbolizer = Symbolizer(File(path).readAsBytesSync());
  } on FormatException {
    throw given.error('dartc build -S did not write $path.');
  }
  const encoding = Utf8Codec(allowMalformed: true);
  while (true) {
    final line = stdin.readLineSync(encoding: encoding);
    if (line == null) break;
    output.writeln(symbolizer.resolve(line));
  }
  if (!symbolizer.missed) return 0;
  errors.writeln('Some calls are not in $path. Is it from the same build?');
  return 1;
}
