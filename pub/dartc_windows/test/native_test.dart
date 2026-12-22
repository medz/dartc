import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_object/coff.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_windows/dartc_windows.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

const _sp = X64Assembler.rsp, _ax = X64Assembler.rax;
const _cx = X64Assembler.rcx, _dx = X64Assembler.rdx;
const _r8 = X64Assembler.r8, _r9 = X64Assembler.r9;

/// A function whose frame holds the shadow space and one word more.
Fragment _framed(String symbol, void Function(X64Assembler) body) {
  final a = X64Assembler()..binaryImmediate(.sub, _sp, 56);
  final entered = a.offset;
  body(a);
  a
    ..binaryImmediate(.add, _sp, 56)
    ..ret();
  final text = a.finish().text;
  return Fragment.assembled(
    symbol,
    text,
    frames: [
      CodeFrame(0, text.bytes.length, [AllocateStep(entered, 56)]),
    ],
  );
}

/// Writes the text that a pointer in constant data names, and exits with a
/// number that it gets through a table, if the storage that starts as zero
/// has the length of the text.
NativeObject _program() {
  const text = 'read through two pointers\n';
  return NativeObject(
    TextSection.assemble([
      _framed('main', (a) {
        a
          ..constant(_cx, -11)
          ..call('GetStdHandle')
          ..mov(_cx, _ax)
          ..lea(_dx, const Memory.relative('pointer'))
          ..load(_dx, const Memory(_dx))
          ..constant(_r8, text.length)
          ..lea(_r9, const Memory.relative('zero', 8))
          ..binary(.xor, _ax, _ax)
          ..store(_ax, const Memory(_sp, offset: 32))
          ..call('WriteFile')
          ..lea(_ax, const Memory.relative('table'))
          ..loadWidth(.i32, _cx, const Memory(_ax))
          ..binary(.add, _cx, _ax)
          ..callRegister(_cx)
          ..mov(_cx, _ax)
          ..load(_ax, const Memory.relative('zero', 8))
          ..binary(.add, _cx, _ax)
          ..binaryImmediate(.sub, _cx, text.length)
          ..call('ExitProcess');
      }),
      Fragment.assembled(
        'seven',
        (X64Assembler()
              ..constant(_ax, 7)
              ..ret())
            .finish()
            .text,
      ),
    ]),
    externals: const ['ExitProcess', 'GetStdHandle', 'WriteFile'],
    constants: {'text': utf8.encode(text)},
    tables: const {
      'table': ['seven'],
    },
    objects: {
      'pointer': DataFragment(Uint8List(8), const {0: 'text'}, writable: false),
      'variable': DataFragment(
        Uint8List(8)..[0] = 35,
        const {},
        writable: true,
      ),
    },
    zeroFill: const {'zero': 16},
  );
}

/// Adds an argument to a variable, and clears that when it is unloaded.
NativeObject _library() => NativeObject(
  TextSection.assemble([
    Fragment.assembled(
      'add',
      (X64Assembler()
            ..load(_ax, const Memory.relative('variable'))
            ..binary(.add, _ax, _cx)
            ..store(_ax, const Memory.relative('variable'))
            ..ret())
          .finish()
          .text,
    ),
    _framed('release', (a) {
      a
        ..constant(_ax, 0)
        ..store(_ax, const Memory.relative('variable'));
    }),
  ]),
  exports: const {'add_to_variable': 'add'},
  finalizer: 'release',
  objects: {
    'variable': DataFragment(Uint8List(8)..[0] = 35, const {}, writable: true),
  },
);

const _caller = r'''
#include <stdio.h>
long long add_to_variable(long long);
int main(void) {
  long long first = add_to_variable(7);
  printf("%lld %lld", first, add_to_variable(8));
}
''';

void _callFromC(File Function(String, List<int>) write) {
  final object = writeCoffObject(_library(), .x64);
  write('adding.dll', linkPeLibrary(_library(), .x64, name: 'adding.dll'));
  final caller = write('caller.c', utf8.encode(_caller));
  for (final file in [
    write('object.obj', object),
    write(
      'static.lib',
      writeCoffArchive(object, 'a long name of an object.obj', const [
        'add_to_variable',
      ]),
    ),
    write(
      'adding.lib',
      writeImportLibrary(.x64, 'adding.dll', const ['add_to_variable']),
    ),
  ]) {
    final program = '${file.path}.exe';
    final compiled = Process.runSync('clang', [
      caller.path,
      file.path,
      '-o',
      program,
    ]);
    expect(compiled.exitCode, 0, reason: '${compiled.stderr}');
    expect(Process.runSync(program, const []).stdout, '42 50');
  }
}

void main() {
  late final Directory work;
  setUpAll(() => work = Directory.systemTemp.createTempSync('dartc_windows'));
  tearDownAll(() => work.deleteSync(recursive: true));

  File write(String name, List<int> bytes) =>
      File('${work.path}${Platform.pathSeparator}$name')
        ..writeAsBytesSync(bytes, flush: true);

  test('an image and an object have the parts that Windows reads', () {
    final image = linkPe(_program(), .x64, entry: 'main').bytes;
    final words = ByteData.sublistView(image);
    int half(int at) => words.getUint16(at, .little);
    int word(int at) => words.getUint32(at, .little);
    final header = word(60);
    expect(latin1.decode(image.sublist(header, header + 4)), 'PE\x00\x00');
    expect(half(header + 4), 0x8664);
    final count = half(header + 6), sections = header + 24 + half(header + 20);
    var memory = 4096, file = word(header + 24 + 60);
    for (var i = 0; i < count; i++) {
      final at = sections + i * CoffHeaders.sectionBytes;
      expect(word(at + 12), memory);
      expect(word(at + 20), file);
      memory = aligned(memory + word(at + 8), 4096);
      file += word(at + 16);
    }
    expect(word(header + 24 + 56), memory);
    expect(image, hasLength(file));
  });

  group('on Windows', () {
    test('a program writes through its imports and exits', () {
      final file = write(
        'program.exe',
        linkPe(_program(), .x64, entry: 'main', namesFunctions: true).bytes,
      );
      final result = Process.runSync(file.path, const []);
      expect(
        (result.exitCode, result.stdout, result.stderr),
        (7, 'read through two pointers\n', ''),
      );
    });

    test('a program loads a library and calls it', () {
      final file = write(
        'adding.dll',
        linkPeLibrary(_library(), .x64, name: 'adding.dll'),
      );
      final library = DynamicLibrary.open(file.path);
      final add = library
          .lookupFunction<Int64 Function(Int64), int Function(int)>(
            'add_to_variable',
          );
      expect([add(7), add(8)], [42, 50]);
      library.close();
    });

    test(
      'C calls an object, a static library and a DLL',
      () => _callFromC(write),
    );
  }, testOn: 'windows');
}
