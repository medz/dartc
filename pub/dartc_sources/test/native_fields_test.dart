import 'dart:io';

import 'package:dartc/compiler_api.dart' show CompileFailure;
import 'package:dartc_sources/dartc_sources.dart';
import 'package:test/test.dart';

/// What is wrong in each class is behind `//!` in its line.
/// [Struct](https://api.dart.dev/stable/dart-ffi/Struct-class.html)
const _code = '''
import 'dart:ffi';

final class Right extends Struct {
  @Int8()
  external int small;
  @Size()
  external int size;
  @Float()
  external double number;
  @Bool()
  external bool isSet;
  external Pointer<Void> data;
  external Choice choice;
  @Array(2, 3)
  external Array<Array<Uint8>> bytes;
  static int count = 0;
  int get twice => size * 2;
}

final class Choice extends Union {
  external Pointer<Right> next;
  @Array.multi([4])
  external Array<Pointer<Right>> all;
}

@Packed(1)
final class Tight extends Struct {
  @Array.variable()
  external Array<Uint8> rest;
}

final class Empty extends Struct {} //! has at least one field.

@Packed(3) //! packed to 1, 2, 4, 8 or 16 bytes.
final class Loose extends Struct {
  @Int8()
  external int a;
}

final class Own extends Struct {
  int? a; //! is external.
}

final class Unmarked extends Struct {
  external int a; //! has to give an integer.
}

final class Mismatched extends Struct {
  @Double() //! has to be an integer here.
  external int a;
}

final class Twice extends Struct {
  @Int8()
  @Int16() //! has to be an integer here.
  external int a;
}

final class Marked extends Struct {
  @Int8() //! No type of C belongs
  external Pointer<Void> a;
}

final class Text extends Struct {
  external String a; //! does not have the type 'String'.
}

final class Absent extends Struct {
  external Right? a; //! does not have the type 'Right?'.
}

final class Endless extends Struct {
  external Array<Int8> a; //! says once how long it is.
}

final class Flat extends Struct {
  @Array(2) //! has 2 dimensions.
  external Array<Array<Int8>> a;
}

final class Negative extends Struct {
  @Array(-1) //! has at least one element.
  external Array<Int8> a;
}

final class Shapeless extends Struct {
  @Array(1)
  external Array<Struct> a; //! 'Struct' has no size in C.
}

void main() {
  Right(); //! Only the memory of C has instances
}
''';

void main() {
  test('structs and unions have fields that C has too', () {
    final work = Directory.systemTemp.createTempSync('dartc-native-');
    addTearDown(() => work.deleteSync(recursive: true));
    final path = '${work.path}/main.dart';
    File(path).writeAsStringSync(_code);
    final standard = StandardLibraries.read(
      Directory.current.uri.resolve('../../'),
    );
    final found = <int, String>{};
    try {
      Program.load(path, standard);
    } on CompileFailure catch (failure) {
      for (final problem in failure.problems) {
        found[problem.line] = problem.message;
      }
    }
    final expected = {
      for (final (index, line) in _code.split('\n').indexed)
        if (line.split('//! ') case [_, final message]) index + 1: message,
    };
    expect(found.keys, unorderedEquals(expected.keys));
    expected.forEach((line, message) {
      expect(found[line], contains(message), reason: 'line $line');
    });
  });
}
