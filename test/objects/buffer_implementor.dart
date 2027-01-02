// Methods of a StringBuffer, taken as function values, when a class implements
// StringBuffer without extending it.
class Sink implements StringBuffer {
  final _buffer = StringBuffer();

  @override
  void write(Object? object) => _buffer.write(object);

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      _buffer.writeAll(objects, separator);

  @override
  void writeln([Object? object = '']) => _buffer.writeln(object);

  @override
  void writeCharCode(int code) => _buffer.writeCharCode(code);

  @override
  void clear() => _buffer.clear();

  @override
  int get length => _buffer.length;

  @override
  bool get isEmpty => _buffer.isEmpty;

  @override
  bool get isNotEmpty => _buffer.isNotEmpty;

  @override
  String toString() => _buffer.toString();
}

String textOf(String Function() toText) => toText();

void main() {
  final sink = Sink()..write('sink');
  final buffer = StringBuffer()..write('buffer');
  print(textOf(buffer.toString));
  print(sink);
  final write = buffer.write, writeAll = buffer.writeAll, clear = buffer.clear;
  write(' \u0100');
  writeAll([1, 2], ',');
  print(textOf(buffer.toString));
  clear();
  print(buffer.isEmpty);
  for (final StringBuffer each in [buffer, sink]) {
    final add = each.write;
    add('!');
    print(textOf(each.toString));
  }
}
