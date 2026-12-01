import 'dart:math';

import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';

const _program = '''
abstract class Shape {
  int area();
}

class Square implements Shape {
  final int side;
  Square(this.side);

  @override
  int area() => side * side;
}

int total(List<Shape> shapes) {
  var sum = 0;
  for (final shape in shapes) {
    sum += shape.area();
  }
  return sum;
}

void main() {
  print(total([Square(2)]));
}
''';

void main() {
  late ProgramSizes sizes;
  late Uri source;

  setUpAll(() async {
    final directory = writeSources({'main.dart': _program});
    source = Uri.file('${directory.path}/main.dart');
    sizes = await measureProgram(
      source.toFilePath(),
      const CompileOptions(optimizations: {}),
    );
  });

  FunctionSize named(String name) =>
      sizes.functions.singleWhere((function) => function.name.endsWith(name));

  test('parts make up the file', () {
    final parts = sizes.parts.values.fold(0, (sum, bytes) => sum + bytes);
    expect(parts, sizes.fileBytes);
    expect(sizes.parts['code'], greaterThan(0));
    expect(sizes.parts['stack maps'], greaterThan(0));
    expect(sizes.parts['dispatch table'], greaterThan(0));
  });

  test('functions make up the code, largest first', () {
    final functions = sizes.functions;
    final bytes = functions.fold(0, (sum, function) => sum + function.bytes);
    expect(bytes, sizes.parts['code']);
    for (var i = 1; i < functions.length; i++) {
      expect(functions[i - 1].bytes, greaterThanOrEqualTo(functions[i].bytes));
    }
    expect({
      for (final function in functions) function.name,
    }, hasLength(functions.length));
  });

  test('printing a result leaves out JSON and missing-method dispatch', () {
    expect(
      sizes.functions.map((f) => f.library),
      isNot(contains(Uri.parse('dart:convert'))),
    );
    expect(
      sizes.functions.map((f) => f.owner),
      isNot(contains('NoSuchMethodError')),
    );
  });

  test(
    'formatting an iterable is reachable when its receiver is built',
    () async {
      for (final runes in [false, true]) {
        final value = runes ? "'hello'.runes" : "'hello'";
        final directory = writeSources({
          'main.dart': 'void main() => print($value);',
        });
        final sizes = await measureProgram('${directory.path}/main.dart');
        expect(
          sizes.functions.any(
            (f) => f.name.endsWith('._iterablePartsToStrings'),
          ),
          runes,
        );
      }
    },
  );

  test('a function tells what declares it', () {
    final area = named('.Square.area');
    expect(area.library, source);
    expect(area.owner, 'Square');
    expect(named('.total').owner, isNull);
    expect(named('.print').library, Uri.parse('dart:core'));
  });

  test(
    'pointer views reach exactly their generated set of array kinds',
    () async {
      const kinds = {
        'Int8': 'Int8',
        'Uint8': 'Uint8',
        'Int16': 'Int16',
        'Uint16': 'Uint16',
        'Int32': 'Int32',
        'Uint32': 'Uint32',
        'Int64': 'Int64',
        'Uint64': 'Uint64',
        'Float': 'Float32',
        'Double': 'Float64',
      };
      final random = Random(116);
      for (final count in [1, 4]) {
        final chosen = (kinds.keys.toList()..shuffle(random)).take(count);
        final source = [
          "import 'dart:ffi';",
          'void main() {',
          for (final kind in chosen)
            '  print(Pointer<$kind>.fromAddress(0).asTypedList(0));',
          '}',
        ].join('\n');
        final directory = writeSources({'main.dart': source});
        final sizes = await measureProgram(
          '${directory.path}/main.dart',
          const CompileOptions(optimizations: {}),
        );
        final actual = {
          for (final f in sizes.functions)
            if (f.owner case final owner?
                when owner.startsWith('_External') && owner.endsWith('Array'))
              owner,
        };
        final expected = {
          for (final kind in chosen) '_External${kinds[kind]}Array',
        };
        expect(actual, expected, reason: 'pointer types: $chosen');
      }
    },
  );

  test('a call on objects tells where it is and where they are made', () {
    final steps = named('.Square.area').why;
    expect(
      [for (final step in steps) step.how],
      ['a call of area on Square', 'used', 'the entry of the program'],
    );
    expect(steps[0].name, endsWith('.Square.area'));
    expect(steps[0].createdBy, endsWith('.main'));
    expect(steps[1].name, endsWith('.total'));
    expect(steps[2].name, endsWith('.main'));
  });

  test('every translated function tells why it is there', () {
    for (final function in sizes.functions) {
      if (!function.name.startsWith('dart.')) continue;
      expect(function.why, isNotEmpty, reason: function.name);
      expect(function.why.first.name, function.name);
    }
  });

  test('what lowering makes has no reason and no library', () {
    final start = sizes.functions.singleWhere((f) => f.name == '.start');
    expect(start.why, isEmpty);
    expect(start.library, isNull);
  });
}
