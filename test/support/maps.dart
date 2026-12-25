import 'dart:io';

import '../../tool/map.dart' as map;

/// Keeps what the tool prints out of the report of the tests.
final class _Output() implements Stdout {
  @override
  void write(Object? object) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Runs tool/map.dart in this isolate, where it costs no second compilation of
/// dartc.
Future<void> writeMap(List<String> arguments) {
  final totals = _Output();
  return IOOverrides.runZoned(() => map.main(arguments), stdout: () => totals);
}
