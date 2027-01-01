// A method of a StringBuffer, taken as a function value, when a class
// implements StringBuffer without extending it.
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
}
