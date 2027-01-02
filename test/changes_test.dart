@Tags(['native'])
library;

import 'dart:io';

import 'package:dartc_command/dartc_command.dart'
    show Rebuilds, writeExecutable;
import 'package:dartc_driver/dartc_driver.dart' show AssetDemands, parseAssets;
import 'package:test/test.dart';

import 'support/compile.dart';

/// Many kinds of values, and functions that tell them apart.
const _values = r'''
/*parts*/
@Deprecated('old') class Old { @Deprecated('old') static const number = 1 /*number*/; }
class Sized { final label = '/*label*/label', width = 1 /*width*/; late final twice = width * 2 /*width*/; } class Wide extends Sized { num? more = 1; }
class Made { final int a; final got = <int>[]; new(int n) : a = n { /*body*/ got.add(n); } factory twice(int n) { /*body*/ return Made(n * 2); } }
class Pair2(var int a) { final got = <int>[]; this { /*inner*/ got.add(a); } }
abstract class Shape implements Comparable<Shape> { const Shape(); num get area; Object operator +(Object o) => 'plus $o'; Object operator -() => 'minus'; Object operator [](int i) => i; void operator []=(int i, Object o) { print('$i is $o'); } bool operator >(Shape o) => area > o.area; @override int compareTo(Shape o) => area.compareTo(o.area); }
class Square extends Shape { const Square(this.w); final int w; @override num get area => w * w; @override bool operator ==(Object o) => o is Square && o.w == w; @override int get hashCode => w; /*square*/ }
class Circle extends Shape { const Circle(this.r); final double r; @override num get area => r * 3; }
mixin Named { String get name => 'n'; }
class Box<T> { Box(this.v); T v; bool fits(Object? o) => o is T; Box<List<T>> up() => Box([v]); Type get type => T; }
enum Color { red, green; /*static*/ final int first = 5; final int second = 6; Color get next => values[(index + 1) % values.length]; }
extension type Id(int i) { int get twice => i * 2; }
/*declarations*/
bool isA<T>(Object? o) => o is T;
T cast<T>(Object? o) => o as T;
String tell(Object? o) => switch (o) { null => 'null', int i when i > 2 => 'big $i', num n => 'num $n', String s => 'str $s', Shape s => 'shape ${s.area}', (int a, String b) => 'rec $a$b', (x: var q, y: _) => 'named $q', [var a, ...] => 'list $a', Map m => 'map ${m.length}', Function f => 'fn', Color e => 'color ${e.name}', _ => 'other' };
final reg = <Object?>[1, 2.5, 'a', null, true, const Square(2), const Circle(1.5), Color.red, (1, 'b'), (x: 2, y: 3), [1, 'z'], {'k': 1}, {1, 2}, tell, (int a) => a, Box<int>(3), Box<String>('q'), Id(4) /*values*/];
String test(Object? o) => [isA<int>(o), isA<num?>(o), isA<Shape>(o), isA<Comparable<Shape>>(o), isA<Comparable<Object?>>(o), isA<List<int>>(o), isA<Iterable<Object>>(o), isA<(int, String)>(o), isA<(Object?, Object?)>(o), isA<Record>(o), isA<Function>(o), isA<int Function(int)>(o), isA<Object? Function(Never)>(o), isA<Box<Object>>(o), isA<Box<int>>(o), isA<Named>(o), isA<Enum>(o) /*tests*/].map((b) => b ? '1' : '0').join();
void each() { for (final a in reg) { print('${tell(a)} ${test(a)} ${a is Function ? 'f' : '$a ${a.runtimeType}'} ${[for (final b in reg) a == b ? '1' : '0'].join()}'); } }
''';

const _main = r'''
import 'dart:isolate';
import 'values.dart';
/*functions*/
Future<void> main() async {
  each();
  final shapes = <Shape>[const Square(3), const Circle(2), const Square(1) /*shapes*/]..sort();
  print([for (final s in shapes) s.area]);
  print(Box(1).up().up().runtimeType); print(Box<num>(1).fits(2.5)); print(identical(const Square(2), const Square(2)));
  try { cast<String>(3); } catch (e) { print(e); }
  final f = <Object? Function(Object?)>[tell, (o) => '$o' /*closures*/]; print([for (final g in f) g(const Square(5))]);
  print(f[0] == tell); print({tell: 1}[tell]); print({(1, 2): 'r'}[(1, 2)]); print((1, a: 2) == (1, a: 2));
  final p = ReceivePort(); p.sendPort.send([const Square(7), (1, 'm'), {'a': [1]} /*message*/]); print(await p.first);
  final d = <dynamic>[1, 'x', [2] /*dynamic*/]; for (final x in d) { print(x.toString() + '${x.hashCode is int}'); }
  for (final s in shapes) { s[1] = s > const Square(2); print([s + 1, -s, s[3]]); }
  print(await Stream.fromIterable([1, 2]).map((i) => i * 2).toList());
  print([for (final Object? o in [Wide(), Sized()]) if (o case Sized s) [s.label, s.width, s.twice, (o as dynamic).label]]);
  print([Color.green.second, Color.green.next]); print(Old.number); print([Made(4).a, Made(4).got, Made.twice(4).got, Pair2(3).a, Pair2(3).got]);
  /*statements*/
}
''';

/// What each step puts at which places. All else is as at the start.
const _steps = <String, Map<String, String>>{
  'a class': {
    'declarations': r'''class Tri extends Shape { const Tri(this.b); final int b; @override num get area => b / 2; }''',
    'shapes': r''', const Tri(9)''',
    'message': r''', const Tri(8)''',
  },
  'a generic class': {
    'declarations': r'''class Pair<A, B> extends Box<A> implements Comparable<Pair<A, B>> { Pair(super.v, this.b); B b; @override int compareTo(Pair<A, B> o) => 0; }''',
    'values': r''', Pair(1, 'x'), Pair<num, int>(2, 3)''',
    'tests': r''', isA<Pair<int, String>>(o), isA<Pair<Object, Object>>(o)''',
  },
  'records of other shapes': {
    'values': r''', (1, 2), (1.5, 'b'), (x: 'w', y: 3), (true, 'b'), (z: 1)''',
    'tests': r''', isA<(num, Object)>(o), isA<({int z})>(o)''',
  },
  'closures': {
    'closures': r''', (o) => test(o), Box<Shape>(const Circle(1)).fits''',
    'statements': r'''final b = Box(2); print(b.fits == b.fits); print(b.fits == Box(2).fits); final Function q = (int z) => z + 1; print(q(4)); print(Function.apply(q, [5]));''',
  },
  'a sealed class': {
    'declarations': r'''sealed class S {} class S1 extends S { int a = 1; } class S2 extends S { String b = 'two'; } String s(S x) => switch (x) { S1(:final a) => 'a$a', S2(:final b) => 'b$b' };''',
    'statements': r'''print([s(S1()), s(S2())]);''',
    'values': r''', S1(), S2()''',
  },
  'one more class below it': {
    'declarations': r'''sealed class S {} class S1 extends S { int a = 1; } class S3 extends S1 { double c = .5; } class S2 extends S { String b = 'two'; } String s(S x) => switch (x) { S3(:final c) => 'c$c', S1(:final a) => 'a$a', S2(:final b) => 'b$b' };''',
    'statements': r'''print([s(S1()), s(S2()), s(S3())]);''',
    'values': r''', S1(), S2(), S3()''',
  },
  'a method that replaces an inherited one': {
    'square': r'''@override String toString() => 'Square of $w';''',
  },
  'operators that replace inherited ones': {
    'square': r'''@override Object operator +(Object o) => 'more $o'; @override Object operator -() => 'less';''',
  },
  'others': {
    'square': r'''@override Object operator [](int i) => -i; @override void operator []=(int i, Object o) => print('$o at $i'); @override bool operator >(Shape o) => false;''',
  },
  'a field': {
    'square': r'''String get more => 'm$w'; final int extra = 4;''',
    'statements': r'''print(const Square(3).extra);''',
  },
  'a field of an enum that is static then': {'static': 'static'},
  'keys': {
    'declarations': r'''class K { const K(this.i); final int i; @override int get hashCode => i % 3; @override bool operator ==(Object o) => o is K && o.i == i; @override String toString() => 'K$i'; }''',
    'statements': r'''print({for (var i = 0; i < 9; i++) K(i ~/ 2): i}); print(<Object, int>{1: 1, const K(1): 2, 'a': 3}[K(1)]);''',
    'values': r''', K(5), const K(5)''',
  },
  'noSuchMethod': {
    'declarations': r'''class N implements Shape { @override dynamic noSuchMethod(Invocation i) => i.isGetter ? 11 : -1; }''',
    'values': r''', N()''',
    'shapes': r''', N()''',
  },
  'dynamic calls': {
    'declarations': r'''class C1 { int call(int x) => x * 2; int go() => 1; } class C2 { String go() => 'g'; }''',
    'statements': r'''dynamic z = C1(); print(z(4)); print(z.go()); z = C2(); print(z.go()); int Function(int) t = C1().call; print(t(8)); try { z.nope(); } catch (e) { print('no'); }''',
  },
  'functions that wait': {
    'functions': r'''Stream<int> gen(int n) async* { for (var i = 0; i < n; i++) { yield i; } } Future<T> later<T>(T v) async { await null; return v; }''',
    'statements': r'''print(await gen(4).map((i) => i * 2).toList()); print(await later(const Square(2))); print((await Future.wait([later(1), later(2)])).length);''',
  },
  'a variable that starts with a number': {
    'declarations': 'var count = 41; double half = -.5;',
    'statements': r"count++; half++; print('$count $half');",
  },
  'types as values': {
    'statements': r'''print([int, String, Shape, Box<int>, Box<Shape>, List<Color>, (int,), dynamic]); print(Box<int>(1).type == int); print(<Type, int>{Shape: 1, Color: 2}[Color]); print(Box<Shape Function(int)>((i) => Square(i)).type);''',
  },
  'a class below a generic one': {
    'declarations': r'''class LB<T> extends Box<T> { LB(super.v); @override Box<List<T>> up() => LB([v, v]); } List<List<T>> twice<T>(T v) => [[v], List.filled(2, v)];''',
    'values': r''', LB(7), LB(1.5)''',
    'statements': r'''print(LB(7).up().up().v); print(twice(3)); print(twice(2.5).runtimeType); print(twice('s')); for (final Box<Object> b in [LB(7), LB(1.5), LB('x'), Box(3)]) { print(b.up().runtimeType); }''',
  },
  'lists of a new class': {
    'declarations':
        r'''class NQ extends Square with Named { const NQ() : super(6); }''',
    'values': r''', <NQ>[NQ()], <NQ>{}, Box<NQ>(NQ())''',
    'tests': r''', isA<List<Square>>(o), isA<List<Named>>(o), isA<Iterable<Comparable<Object>>>(o), isA<Box<Shape>>(o)''',
    'statements': r'''print(<NQ>[] is List<Square>); print((<NQ>[] as Object) is List<Comparable<Shape>>);''',
  },
  'all as it was': {},
  'a constant of a class with metadata': {'number': '+ 1'},
  'what variables of objects start with': {
    'width': '+ 2',
    'label': r'''new ''',
  },
  'the body of constructors': {'body': 'n++;', 'inner': 'a++;'},
  'a class that is in a part then': {
    'declarations':
        r'''class Moved extends Circle { const Moved() : super(1); }''',
    'values': r''', const Moved()''',
  },
  'that part': {
    'parts': r'''part 'more.dart';''',
    'part': r'''class Moved extends Circle { const Moved() : super(1); @override num get area => 77; }''',
    'values': r''', const Moved()''',
  },
  'no part': {},
};

/// A program whose library `tests` sees none of the others.
const _meant = {
  'kinds': r'''
mixin Mine { String get own => 'mine'; }
mixin Yours implements Comparable<Object> { String get own => 'yours'; @override int compareTo(Object o) => 0; }
class One { Object say() => 'one'; }
class Two implements Comparable<Two> { int get two => 2; Object say() => two; @override int compareTo(Two o) => 0; }
typedef Base = One;
typedef Told = int;
const start = 1;
abstract class Above { int give(int a); }
''',
  'others': r'''
export 'kinds.dart' hide Mine;
mixin Mine implements Comparable<Object> { String get own => 'other'; @override int compareTo(Object o) => 1; }
''',
  'values': r'''
import 'kinds.dart';
class Alias = Object with Mine;
class Below extends Base { final first = start; }
class Given extends Above { @override give(a) => a; }
class Teller { Told tell(Told a) => a; }
final all = <Object>[Alias(), Below(), Given(), Teller(), Given().give, Teller().tell];
''',
  'tests': r'''
String test(Object o) => [o is Comparable<Object>, o is Comparable, o is int Function(int), o is num Function(num), o is Object Function(Never)].join(' ');
Object? tried(Object? Function() f) { try { return f(); } on NoSuchMethodError { return 'none'; } on TypeError { return 'type'; } }
void tell(List<Object> all) { for (final dynamic o in all) { print([test(o), o.runtimeType, tried(() => o.own), tried(() => o.say()), tried(() => o.first), tried(() => o.give(1)), tried(() => o.give(1.5)), tried(() => o.tell(2)), tried(() => o.tell(2.5))]); } }
''',
  'main': r'''
import 'tests.dart';
import 'values.dart';
void main() => tell(all);
''',
};

const _meanings = [
  {'= Object with Mine': '= Object with Yours'},
  {'Base = One': 'Base = Two'},
  {'Told = int': 'Told = num'},
  {'start = 1': 'start = 1.5'},
  {'start = 1': "start = 's'"},
  {'int give(int a)': 'num give(num a)'},
  {"import 'kinds.dart'": "import 'others.dart'"},
  <String, String>{},
];

void main() {
  test('each change gives the program that a whole build gives', () async {
    final made = Directory.systemTemp.createTempSync('dartc-changes-');
    addTearDown(() => made.deleteSync(recursive: true));
    final main = '${made.path}/main.dart', program = '${made.path}/program.exe';
    Rebuilds fresh() =>
        Rebuilds(main, libraries, CompileOptions(target: target));
    final builds = fresh();

    Future<String> told(Rebuilds builds) async {
      await writeExecutable((await builds.build()).stream, program);
      final result = (await runTestProgram(program))!;
      return '${result.stdout}${result.stderr}${result.exitCode}';
    }

    void write([Map<String, String> changes = const {}]) {
      for (final (name, text) in [
        ('values', _values),
        ('main', _main),
        ('more', "part of 'values.dart';\n/*part*/"),
      ]) {
        File('${made.path}/$name.dart').writeAsStringSync(
          text.replaceAllMapped(
            RegExp(r'/\*(\w+)\*/'),
            (place) => changes[place[1]] ?? '',
          ),
        );
      }
    }

    write();
    await told(builds);
    for (final MapEntry(key: step, value: changes) in _steps.entries) {
      write(changes);
      expect(await told(builds), await told(fresh()), reason: step);
      // Only what changed is made, where the system can link it alone.
      final others = step == 'that part' || step == 'no part';
      if (target == .linuxX64) expect(builds.isAnew, others, reason: step);
    }
    // Alone this takes half a minute, next to other suites six times that.
  }, timeout: const Timeout.factor(4));

  test('each change reaches what looks the same but means another', () async {
    final made = Directory.systemTemp.createTempSync('dartc-changes-');
    addTearDown(() => made.deleteSync(recursive: true));
    final main = '${made.path}/main.dart', program = '${made.path}/program.exe';
    Rebuilds fresh() =>
        Rebuilds(main, libraries, CompileOptions(target: target));
    final builds = fresh();
    Future<String> told(Rebuilds builds) async {
      await writeExecutable((await builds.build()).stream, program);
      final result = (await runTestProgram(program))!;
      return '${result.stdout}${result.stderr}${result.exitCode}';
    }

    for (final changes in [const <String, String>{}, ..._meanings]) {
      _meant.forEach((name, text) {
        final now = changes.entries.fold(
          text,
          (text, change) => text.replaceAll(change.key, change.value),
        );
        File('${made.path}/$name.dart').writeAsStringSync(now);
      });
      expect(await told(builds), await told(fresh()), reason: '$changes');
    }
  });

  test(
    'each change of fields reaches code that sees no more than them',
    () async {
      final made = Directory.systemTemp.createTempSync('dartc-changes-');
      addTearDown(() => made.deleteSync(recursive: true));
      final main = '${made.path}/main.dart',
          program = '${made.path}/program.exe';
      void write(String name, String text) =>
          File('${made.path}/$name.dart').writeAsStringSync(text);
      write('between', '''
import 'values.dart';
Many many() => Many();
Color color() => Color.values.last;
''');
      write('main', '''
import 'between.dart';
void main() => print([
  many().say.tell(), many().last, many().list.length, color().first, color().last,
]);
''');
      final builds = Rebuilds(main, libraries, CompileOptions(target: target));
      for (final (type, say, list, isStatic, wanted) in [
        ('int', 'One()', '[1]', '', '[one, 7, 1, 5, 6]'),
        ('int', 'Two()', '[1]', '', '[two, 7, 1, 5, 6]'),
        ('int', 'Two()', 'List.filled(3, 0)', '', '[two, 7, 3, 5, 6]'),
        ('(int, int)', 'One()', '[1, 2]', 'static', '[one, 7, 2, 5, 6]'),
        ('int', 'One()', '[1]', '', '[one, 7, 1, 5, 6]'),
      ]) {
        write('values', '''
abstract class Said { String tell(); }
class One implements Said { @override String tell() => 'one'; }
class Two implements Said { final a = 'two'; @override String tell() => a; }
class Many {
  final Said say = $say;
  final List<int> list = $list;
  ${[for (var i = 0; i < 9; i++) 'late ${i == 4 ? type : 'int'} variable$i;'].join(' ')}
  final int last = 7;
}
enum Color { red, green; $isStatic final int zero = 4; final int first = 5; final int last = 6; }
''');
        await writeExecutable((await builds.build()).stream, program);
        final result = (await runTestProgram(program))!;
        expect(result.exitCode, 0);
        expect('${result.stdout}${result.stderr}'.trim(), wanted);
      }
    },
  );

  test('each change of a class reaches what only names it', () async {
    final made = Directory.systemTemp.createTempSync('dartc-changes-');
    addTearDown(() => made.deleteSync(recursive: true));
    final main = '${made.path}/main.dart', program = '${made.path}/program.exe';
    void write(String name, String text) =>
        File('${made.path}/$name.dart').writeAsStringSync(text);
    write('main', '''
import 'values.dart';
String tell(Object o) {
  final dynamic d = o;
  String s = '\${o.runtimeType}:';
  try { s += '\${d.kept}'; } on NoSuchMethodError { s += '-'; }
  return '\$s.';
}
bool isMarked(Object o) => o is Marked;
String kindOf(Object f) => '\${f is int Function()} \${f is Object Function([int])}';
void main() {
  final pair = Pair();
  print([pair.a, pair.b]);
  print([tell(Other()), tell(Held())]);
  print([kindOf(Maker().id), kindOf(Maker().inner)]);
  print([isMarked(marked()), isMarked(Held())]);
}
''');
    const first = ['int a = 1;', 'int b = 2;'];
    const held = 'final (int, int) kept = (3, 4);';
    const marked = 'class Tagged implements Marked { final tag = 1; }';
    final builds = Rebuilds(main, libraries, CompileOptions(target: target));
    for (final (pair, held, id, inner, here, there) in [
      (first, held, 'int', '', marked, ''),
      (first.reversed, held, 'int', '', marked, ''),
      (first, '(int, int) get kept => (3, 4);', 'int', '', marked, ''),
      (first, held, 'Object', '', marked, ''),
      (first, held, 'int', 'final more = 1;', marked, ''),
      (first, held, 'int', '', '', marked),
      (first, held, 'int', '', marked, ''),
    ]) {
      write('marks', '''
import 'values.dart';
abstract interface class Marked {}
$there
''');
      write('values', '''
import 'marks.dart';
export 'marks.dart';
class Pair { ${pair.join(' ')} }
class Other extends Box<T Function<T>(T)> {}
class Box<T> {}
class Held { $held }
extension type Id($id it) {}
class Inner { $inner }
class Maker { Id id() => Id(1); Inner inner([int a = 1]) => Inner(); }
$here
Object marked() => Tagged();
''');
      await writeExecutable((await builds.build()).stream, program);
      final result = (await runTestProgram(program))!;
      expect(result.exitCode, 0);
      expect('${result.stdout}${result.stderr}'.trim().split('\n'), [
        '[1, 2]',
        '[Other:-., Held:(3, 4).]',
        '[${id == 'int'} false, false true]',
        '[true, false]',
      ]);
    }
  });

  test('each change of an annotation is noticed', () async {
    final made = Directory.systemTemp.createTempSync('dartc-changes-');
    addTearDown(() => made.deleteSync(recursive: true));
    final main = '${made.path}/main.dart', program = '${made.path}/program.exe';
    File(main).writeAsStringSync('''
import 'dart:isolate';
import 'values.dart';
void main() {
  final port = ReceivePort();
  String sent = 'sent';
  try { port.sendPort.send(Held()); } on ArgumentError { sent = 'kept'; }
  port.close();
  print([tell(1), convert(65), sent]);
}
''');
    final builds = Rebuilds(main, libraries, CompileOptions(target: target));
    const print = 'print(a);';
    const unsendable = "@pragma('vm:isolate-unsendable')";
    for (final (heapless, body, symbol, held, wanted) in [
      ('', print, 'abs', '', '1\n[1, 65, sent]'),
      ('@heapless', print, 'abs', '', null),
      ('', print, 'abs', '', '1\n[1, 65, sent]'),
      ('@heapless', '', 'tolower', unsendable, '[1, 97, kept]'),
      ('@heapless', print, 'abs', '', null),
      ('', print, 'abs', '', '1\n[1, 65, sent]'),
    ]) {
      File('${made.path}/values.dart').writeAsStringSync('''
import 'dart:ffi';
import 'dartc:memory';
$heapless int tell(int a) { $body return a; }
@Native<Int Function(Int)>(symbol: '$symbol') external int convert(int a);
$held class Held {}
''');
      if (wanted == null) {
        await expectLater(builds.build, throwsA(isA<CompileFailure>()));
        continue;
      }
      await writeExecutable((await builds.build()).stream, program);
      final result = (await runTestProgram(program))!;
      expect(result.exitCode, 0);
      expect('${result.stdout}${result.stderr}'.trim(), wanted);
    }
  });

  test('each change of memory that C knows reaches all that hold it', () async {
    final made = Directory.systemTemp.createTempSync('dartc-changes-');
    addTearDown(() => made.deleteSync(recursive: true));
    final main = '${made.path}/main.dart', program = '${made.path}/program.exe';
    final builds = Rebuilds(main, libraries, CompileOptions(target: target));
    final abis = [
      for (final system in ['linux', 'macos', 'windows'])
        for (final machine in ['X64', 'Arm64']) '$system$machine',
    ];
    for (final (annotation, size, values, isAnew) in [
      ('Int8', 1, '', true),
      ('Int8', 1, '// A comment.', false),
      ('Int64', 8, '', true),
      ('Int32', 4, '', true),
    ]) {
      File('${made.path}/inner.dart').writeAsStringSync('''
import 'dart:ffi';
final class Inner extends Struct { @$annotation() external int value; }
@AbiSpecificIntegerMapping({${[for (final abi in abis) 'Abi.$abi: $annotation()'].join(', ')}})
final class Own extends AbiSpecificInteger { const Own(); }
final class Around extends Struct { @Own() external int value; }
''');
      File('${made.path}/outer.dart').writeAsStringSync('''
import 'dart:ffi';
import 'inner.dart';
final class Outer extends Struct { external Inner a; external Inner b; }
int sizeOfBoth() => sizeOf<Outer>();
''');
      File(main).writeAsStringSync('''
import 'dart:ffi';
import 'inner.dart';
import 'outer.dart';
void main() {
  $values
  final at = Pointer<Inner>.fromAddress(64);
  print([sizeOf<Inner>(), sizeOfBoth(), (at + 1).address - 64, sizeOf<Around>()]);
}
''');
      await writeExecutable((await builds.build()).stream, program);
      final result = (await runTestProgram(program))!;
      expect(result.stdout, '${[size, 2 * size, size, size]}\n');
      if (target == .linuxX64) expect(builds.isAnew, isAnew);
    }
  });

  test('each change leaves the program its libraries of C', () async {
    final made = Directory.systemTemp.createTempSync('dartc-changes-');
    addTearDown(() => made.deleteSync(recursive: true));
    final main = File('${made.path}/main.dart');
    final builds = Rebuilds(
      main.path,
      libraries,
      CompileOptions(target: target),
    );
    for (final (i, (name, isAnew)) in [
      ('one', true),
      ('one', false),
      ('two', true),
    ].indexed) {
      main.writeAsStringSync('''
import 'dart:ffi';
@Native<Int32 Function()>(assetId: 'a:b')
external int found();
void main(List<String> arguments) => print(arguments.isEmpty ? $i : found());
''');
      final demands = AssetDemands(parseAssets(['a:b=system:$name']));
      await (await builds.build(assets: demands)).stream.drain<void>();
      expect(demands.ids, {'a:b'});
      if (target == .linuxX64) expect(builds.isAnew, isAnew);
    }
  });
}
