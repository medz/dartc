part of 'core.dart';

abstract interface class StringSink {
  void write(Object? object);
  void writeAll(Iterable<dynamic> objects, [String separator = ""]);
  void writeln([Object? object = ""]);
  void writeCharCode(int charCode);
}
