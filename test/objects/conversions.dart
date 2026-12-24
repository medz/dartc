// Text is made of an object only where the program asks for it, in the order
// of the [interpolation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L9761-L9777) or
// of the writes to a [StringBuffer](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/string_buffer.dart).

final log = <String>[];

final class Shown(final String name, {final bool fails = false}) {
  @override
  String toString() {
    log.add('show $name');
    if (fails) throw StateError('no $name');
    return '<$name>';
  }
}

T made<T>(String name, T value) {
  log.add('make $name');
  return value;
}

void show(Object? Function() ask) {
  log.clear();
  Object? answer;
  try {
    answer = ask();
  } on StateError catch (e) {
    answer = e.message;
  }
  print('$answer: ${log.join(', ')}');
}

void buffers() {
  final buffer = StringBuffer('\u6c34');
  show(() {
    buffer
      ..write(made('a', Shown('a')))
      ..writeln(made('b', Shown('\u{1d11e}')))
      ..writeAll([Shown('c'), 1, null], '-')
      ..writeCharCode(0x1d11e);
    return buffer.length;
  });
  // The content is text by now, so asking for it converts nothing.
  show(() => '$buffer'.codeUnits.length);
  print('$buffer');
  show(() => buffer.write(Shown('d', fails: true)));
  show(() => (buffer..writeAll([1, Shown('e', fails: true), 2])).isEmpty);
  buffer
    ..clear()
    ..write('again')
    ..writeln();
  print('${buffer.length} ${buffer.isEmpty} $buffer');
}

/// What a buffer holds is its parts one after another, wherever it grows.
void grown(String start) {
  final buffer = StringBuffer(start);
  var text = start;
  for (var i = -40; i < 40; i++) {
    buffer
      ..write('\u00ff\u0000$i, ')
      ..writeln('and ${i * 123456789}')
      ..write('longer than a word');
    text +=
        '\u00ff\u0000$i, '
        'and ${i * 123456789}\n'
        'longer than a word';
    if ('$buffer' != text || buffer.length != text.length) throw text;
  }
}

/// What reads the [fields](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/errors.dart#L241-L305) of
/// an error or only catches it makes no text.
void errors(List<int> list, int index) {
  show(() {
    try {
      return list[index];
    } on RangeError catch (e) {
      return (e.invalidValue, e.start, e.end, e.name is String);
    }
  });
  show(() {
    try {
      return list.sublist(1, index);
    } on RangeError catch (e) {
      return (e.invalidValue, e.start, e.end);
    }
  });
  try {
    list[index];
  } on RangeError catch (e) {
    // The interface leaves the text open. dartc names the index it refuses.
    print('$e'.contains('$index'));
  }

  final value = Shown('value'), message = Shown('message');
  final error = ArgumentError.value(value, 'name', message);
  show(() {
    try {
      throw error;
    } on ArgumentError catch (e) {
      return identical(e, error) &&
          identical(e.invalidValue, value) &&
          identical(e.message, message);
    }
  });
  // [safeToString](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/core/errors.dart#L75-L78) keeps an
  // error from running the code of the value it refuses. The message is asked.
  show(() {
    final text = '$error';
    return text.contains('name') &&
        text.contains('<message>') &&
        !text.contains('<value>');
  });
}

void main(List<String> args) {
  final a = Shown('a'), b = Shown('\u6c34');
  show(() => '1 ${made('a', a)} \u{1d11e} ${made('b', b)}.');
  final bad = Shown('bad', fails: true);
  show(() => '${made('a', a)}${made('bad', bad)}${made('b', b)}');
  buffers();
  grown('');
  grown('\u6c34');
  errors([1, 2, 3], 7 + args.length);
}
