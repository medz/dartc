import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_object/coff.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_windows/dartc_windows.dart';
import 'package:dartc_windows/services.dart';
import 'package:test/test.dart';

import 'support/machines.dart';

/// Writes the text that a pointer in constant data names, and exits with a
/// number that it gets through a table, if the storage that starts as zero
/// has the length of the text.
NativeObject _program(CoffMachine machine) {
  const text = 'read through two pointers\n';
  final f = WordBuilder(named('main')), b = f.block();
  final written = b.offset(b.add(DataAddress('zero')), 8);
  b.call('WriteFile', [
    b.call('GetStdHandle', [b.number(-11)]),
    b.read(b.add(DataAddress('pointer')), 0),
    b.number(text.length),
    written,
    b.number(0),
  ]);
  final table = b.add(DataAddress('table'));
  final distance = b.add(SignExtendI32(b.add(LoadWord(table, .word32))));
  final seven = b.add(CallAddress(b.add(AddI64(table, distance)), const []));
  final code = b.offset(b.add(AddI64(seven, b.read(written, 0))), -text.length);
  b.end = Return(b.call('ExitProcess', [code]));
  final g = WordBuilder(named('seven')), only = g.block();
  only.end = Return(only.number(7));
  return NativeObject(
    compile(machine, [f.finish(), g.finish()]),
    externals: const ['ExitProcess', 'GetStdHandle', 'WriteFile'],
    constants: {'text': utf8.encode(text)},
    tables: const {
      'table': {0: 'seven'},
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
NativeObject _library(CoffMachine machine) {
  final f = WordBuilder(named('add')), b = f.block(1);
  final variable = b.add(DataAddress('variable'));
  final sum = b.add(AddI64(b.read(variable, 0), b.parameters.single));
  b
    ..write(variable, sum)
    ..end = Return(sum);
  final g = WordBuilder(named('release')), only = g.block();
  final zero = only.number(0);
  only
    ..write(only.add(DataAddress('variable')), zero)
    ..end = Return(zero);
  return NativeObject(
    compile(machine, [f.finish(), g.finish()]),
    exports: const {'add_to_variable': 'add'},
    finalizer: 'release',
    objects: {
      'variable': DataFragment(
        Uint8List(8)..[0] = 35,
        const {},
        writable: true,
      ),
    },
  );
}

const _caller = r'''
#include <stdio.h>
long long add_to_variable(long long);
int main(void) {
  long long first = add_to_variable(7);
  printf("%lld %lld", first, add_to_variable(8));
}
''';

void _callFromC(File Function(String, List<int>) write) {
  final object = writeCoffObject(_library(thisMachine), thisMachine);
  write(
    'adding.dll',
    linkPeLibrary(_library(thisMachine), thisMachine, name: 'adding.dll'),
  );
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
      writeImportLibrary(thisMachine, 'adding.dll', const ['add_to_variable']),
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

/// Exits with 0 if the process has `free`, which nothing that it imports has,
/// and no function of a name that no library has.
NativeObject _lookup(CoffMachine machine) {
  final services = const WindowsServices().bodies(
    symbol: (d) => d.name,
    isCommand: true,
    foreign: true,
    workers: false,
    resources: false,
  );
  final f = WordBuilder(named('main')), b = f.block();
  ValueId find(String name) =>
      b.add(CallDirect(findSymbol, [b.number(0), b.add(DataAddress(name))]));
  final lacks = b.add(EqualI64(find('wanted'), b.number(0)));
  final code = b.add(OrI64(lacks, find('unknown')));
  b.end = Return(b.call('ExitProcess', [code]));
  return NativeObject(
    compile(machine, [
      f.finish(),
      for (final d in [findSymbol, nativeAllocate, nativeFree]) services[d]!(),
    ]),
    externals: const [
      'ExitProcess',
      'GetModuleHandleExW',
      'GetProcAddress',
      'GetProcessHeap',
      'HeapAlloc',
      'HeapFree',
      'K32EnumProcessModules',
      'LoadLibraryExW',
    ],
    constants: {
      'wanted': utf8.encode('free\x00'),
      'unknown': utf8.encode('surely_no_such_function\x00'),
    },
  );
}

void _findFromProcess(File Function(String, List<int>) write) {
  final image = linkPe(_lookup(thisMachine), thisMachine, entry: 'main');
  final file = write('lookup.exe', image.bytes);
  expect(Process.runSync(file.path, const []).exitCode, 0);
}

/// The bytes follow the reference page of ARM64 exception handling.
void _describe() {
  List<int> entry(int length, List<FrameStep> steps) =>
      CoffUnwinding([CodeFrame(0, length, steps)], .arm64).entries;
  // Saves of X19 with X20, the record, X21 with X22, X23, D8 with D9 and D10.
  expect(
    entry(44, const [
      SaveStep(4, 19, second: 20, moved: 160),
      SaveStep(8, 29, second: 30, offset: 144),
      RecordStep(12, 144),
      SaveStep(16, 21, second: 22, offset: 16),
      SaveStep(20, 23, offset: 32),
      SaveStep(24, 40, second: 41, offset: 40),
      SaveStep(28, 42, offset: 56),
      AllocateStep(32, 1024),
      TouchStep(36),
      AllocateStep(40, 48),
    ]),
    [
      ...[11, 0, 0, 5 << 3, 0x03, 0xe3, 0xc0, 0x40, 0xdc, 0x87, 0xd8, 0x05],
      ...[0xd1, 0x04, 0xc8, 0x82, 0xe2, 18, 0x52, 0xcc, 0x13, 0xe4, 0xe3, 0xe3],
    ],
  );
  expect(
    entry(12, const [
      SaveStep(4, 19, moved: 32),
      RecordStep(8, 0),
      AllocateStep(12, 1 << 20),
    ]),
    [3, 0, 0, 2 << 3, 0xe0, 1, 0, 0, 0xe1, 0xd4, 0x03, 0xe4],
  );
}

void main() {
  late final Directory work;
  setUpAll(() => work = Directory.systemTemp.createTempSync('dartc_windows'));
  tearDownAll(() => work.deleteSync(recursive: true));

  File write(String name, List<int> bytes) =>
      File('${work.path}${Platform.pathSeparator}$name')
        ..writeAsBytesSync(bytes, flush: true);

  for (final machine in CoffMachine.values) {
    test('an image for ${machine.name} has the parts that Windows reads', () {
      final image = linkPe(_program(machine), machine, entry: 'main').bytes;
      final words = ByteData.sublistView(image);
      int half(int at) => words.getUint16(at, .little);
      int word(int at) => words.getUint32(at, .little);
      final header = word(60);
      expect(latin1.decode(image.sublist(header, header + 4)), 'PE\x00\x00');
      expect(half(header + 4), machine.number);
      final count = half(header + 6),
          sections = header + 24 + half(header + 20);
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
  }

  test('the tables tell how ARM64 code enters a function', _describe);

  group('on Windows', () {
    test('a program writes through its imports and exits', () {
      final file = write(
        'program.exe',
        linkPe(
          _program(thisMachine),
          thisMachine,
          entry: 'main',
          namesFunctions: true,
        ).bytes,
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
        linkPeLibrary(_library(thisMachine), thisMachine, name: 'adding.dll'),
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
      'a program finds a function of the C runtime by its name',
      () => _findFromProcess(write),
    );

    test(
      'C calls an object, a static library and a DLL',
      () => _callFromC(write),
    );
  }, testOn: 'windows');
}
