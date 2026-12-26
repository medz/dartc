@Tags(['native'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';

import 'support/compile.dart';
import 'support/maps.dart';

/// A program holds only what it needs of a facility that it shares with others.
void main() {
  late Directory work;
  setUpAll(() => work = Directory.systemTemp.createTempSync('dartc-images-'));
  tearDownAll(() => work.deleteSync(recursive: true));

  Future<Uint8List> image(String text, [List<String> flags = const []]) async {
    final source = File('${work.path}/main.dart')..writeAsStringSync(text);
    final program = File('${work.path}/program');
    await buildTo(program.path, source.path, flags);
    return program.readAsBytesSync();
  }

  test(
    'a seeded generator leaves out the random numbers of the system',
    () async {
      // Only the source that the system may lack can fail with this message.
      final missing = contains('The system has no source of random numbers');
      for (final (seed, holds) in [
        ('args.length', isNot(missing)),
        ('', missing),
      ]) {
        final bytes = await image('''
import 'dart:math';
void main(List<String> args) => print(Random($seed).nextInt(9));
''');
        expect(latin1.decode(bytes), holds);
      }
    },
  );

  // The optimizer finds these comparisons by the names of library functions.
  // Where there is only one, they are inlined before it looks.
  test('the units of texts are compared without the texts', () async {
    final symbols = latin1.decode(
      await image(
        '''
void main(List<String> args) {
  final text = args.first;
  print(text[0] == 'o');
  print(text[1] == text[2]);
}
''',
        const ['--symbols'],
      ),
    );
    expect(symbols, isNot(contains('_textEquals')));
    expect(symbols, isNot(contains('_textOfUnit')));
  });

  test('a program that handles only the value has no names', () async {
    for (final (clause, reads) in [('error', false), ('error, trace', true)]) {
      final source = File('${work.path}/names.dart')
        ..writeAsStringSync('''
int burrow(int n) => n == 0 ? throw 'bottom' : 1 + burrow(n - 1);
void main(List<String> args) {
  try {
    print(burrow(args.length));
  } catch ($clause) {
    print(${reads ? r"'$error $trace'" : 'error'});
  }
}
''');
      final program = '${work.path}/names';
      await writeMap([source.path, '-o', program]);
      final map = File('$program.map').readAsStringSync();
      expect(map.contains('dartc.functionNames'), reads);
    }
  });

  test('a trace has the names of many functions, near and far', () async {
    // Functions with the same code would share a name.
    final names = [for (var i = 0; i < 100; i++) 'named${i * i}'];
    final executable = await build(
      (File('${work.path}/many.dart')..writeAsStringSync('''
@pragma('vm:never-inline')
String line(StackTrace trace) => '\$trace'.split('\\n')[0];
${[for (final name in names) '''
String $name() => '\${line(StackTrace.current)} $name';
'''].join()}
@pragma('vm:never-inline')
String long(int n) {
  ${[for (var i = 0; i < 4000; i++) 'n = n * $i ^ n >> ${i % 7};'].join('\n  ')}
  return '\${line(StackTrace.current)} \${n.bitLength < 64}';
}
void main(List<String> args) {
  print(long(args.length));
  // What has just one call may become a part of its caller.
  ${[
            for (final name in [...names, ...names]) 'print($name());',
          ].join('\n  ')}
}
'''))
          .path,
    );
    await expectRuns(
      executable,
      output: [
        '#0 long true',
        for (final name in [...names, ...names]) '#0 $name $name',
        '',
      ].join('\n'),
    );
  });

  test('a client of TCP alone knows nothing of TLS', () async {
    for (final (type, uses) in [('Socket', false), ('SecureSocket', true)]) {
      final bytes = latin1.decode(
        await image('''
import 'dart:io';
Future<void> main(List<String> args) async {
  final socket = await $type.connect(args.first, int.parse(args.last));
  await socket.close();
}
'''),
      );
      for (final name in switch (target.system) {
        .macos => ['Network.framework/', 'Security.framework/'],
        .windows => ['SECUR32.dll', 'CRYPT32.dll'],
        _ => ['The other side does not speak TLS.'],
      }) {
        expect(bytes.contains(name), uses, reason: name);
      }
      if (target.system == .linux) {
        // No system has to bring a library, not even that of C.
        expect(bytes, isNot(contains('.so.')), reason: type);
      }
    }
  });

  test('a function that nobody times is only called', () async {
    Future<Uint8List> timed(String time) => image('''
import 'dart:developer';
T only<T>(String name, T Function() function, {Map? arguments, Flow? flow}) =>
    function();
int calls = 0;
int work() => ++calls < 0 ? throw calls : calls * 3;
void main(List<String> args) {
  var sum = 0;
  for (var i = 0; i < args.length; i++) {
    sum += $time('format', work);
  }
  try {
    $time('last', () => throw sum);
  } on int catch (error) {
    print(error);
  }
}
''');
    final only = await timed('only'), sync = await timed('Timeline.timeSync');
    expect(sync, hasLength(only.length));
    // The identity of the file, of 16 bytes, and one hash follow the names.
    final differences = [
      for (final (i, byte) in sync.indexed)
        if (byte != only[i]) i,
    ];
    expect(differences.length, lessThanOrEqualTo(48));
  });

  // The [arguments of a call](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L13358-L13363)
  // can only be wrong where an object has a narrower type argument than its
  // type says. Elsewhere a program is the one that never uses the argument.
  test('exact type arguments cost neither checks nor storage', () async {
    Future<Uint8List> kept(String taken, String made) => image('''
class Animal(final int legs);
class Cat(super.legs) extends Animal;
class Keeper<T>(final void Function($taken) feed);
void main(List<String> args) {
  final Keeper<Animal> keeper = $made((x) => print(x.legs));
  for (var i = 0; i < args.length + 2; i++) {
    keeper.feed(Animal(i));
  }
}
''');
    final exact = await kept('T', 'Keeper<Animal>');
    expect(exact, await kept('Animal', 'Keeper<Animal>'));
    expect(await kept('T', 'Keeper<Cat>'), isNot(exact));
  });
}
