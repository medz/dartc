part of 'core.dart';

class StringBuffer implements StringSink {
  external StringBuffer([Object content = ""]);
  external int get length;
  external bool get isEmpty;
  external bool get isNotEmpty;
  external void write(Object? object);
  external void writeCharCode(int charCode);
  external void writeAll(Iterable<dynamic> objects, [String separator = ""]);
  external void writeln([Object? obj = ""]);
  external void clear();
  external String toString();
}
