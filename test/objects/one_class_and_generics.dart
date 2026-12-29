// Parameters that take objects of one class and those of a generic one.
abstract interface class Mark {}

enum Color implements Mark { red, green, blue, grey }

class Shape<T>(final int at) implements Mark;

class Dot<T>(super.at) extends Shape<T>;

String colorOf(Mark mark) => switch (mark) {
  Color.red => 'red',
  Color.green => 'green',
  Color.blue => 'blue',
  _ => 'none',
};

String colorOfShape(Shape<Object> shape) => colorOf(shape);

String textOf(Object? value) => '<$value>';

String textOfShape(Shape<Object> shape) => textOf(shape);

class Lines<T>(final List<T> all, final T Function(Object?) read)
    implements StringSink {
  @override
  void write(Object? object) => all.add(read(object));
  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      objects.forEach(write);
  @override
  void writeCharCode(int code) => write(String.fromCharCode(code));
  @override
  void writeln([Object? object = '']) => write('$object;');
}

void count(StringSink sink, int n) {
  for (var i = 0; i < n; i++) {
    sink.write('$i: ');
  }
  sink.writeln('$n in all');
}

void countLines(Lines<Object> lines, int n) => count(lines, n);

void main() {
  print([for (final color in Color.values) colorOf(color)]);
  print([
    for (final shape in <Shape<Object>>[
      Dot<int>(0),
      Shape<String>(1),
      Dot<Object>(2),
    ])
      colorOfShape(shape),
  ]);
  print(textOf(Color.red));
  print([
    for (final shape in <Shape<Object>>[Dot<int>(0), Shape<String>(1)])
      textOfShape(shape).startsWith('<Instance of'),
  ]);
  final buffer = StringBuffer();
  count(buffer, 2);
  print(buffer);
  final texts = <String>[], lengths = <int>[];
  for (final lines in <Lines<Object>>[
    Lines<String>(texts, (o) => '$o'),
    Lines<int>(lengths, (o) => '$o'.length),
  ]) {
    countLines(lines, 1);
  }
  print('$texts $lengths');
}
