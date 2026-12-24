import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_windows/dartc_windows.dart';
import 'package:dartc_windows/services.dart';
import 'package:test/test.dart';

import 'support/machines.dart';

/// Command lines and the arguments that the C runtime of Microsoft reads from
/// them, the name of the program first.
const _lines = {
  '': [''],
  'p a b': ['p', 'a', 'b'],
  'p   a\t\tb  ': ['p', 'a', 'b'],
  ' a': ['', 'a'],
  r'"C:\Program Files\p.exe" x': [r'C:\Program Files\p.exe', 'x'],
  'p"r o"g x': ['pr og', 'x'],
  r'C:\dir\"p q" x': [r'C:\dir\p q', 'x'],
  '"p""q" x': ['pq', 'x'],
  'p "" a ""': ['p', '', 'a', ''],
  'p "a b" c"d e"f': ['p', 'a b', 'cd ef'],
  'p "a b': ['p', 'a b'],
  r'p a\b a\\b a\\': ['p', r'a\b', r'a\\b', r'a\\'],
  r'p \"a\"': ['p', '"a"'],
  r'p a\\"b c" d': ['p', r'a\b c', 'd'],
  r'p a\\\"b c': ['p', r'a\"b', 'c'],
  r'p a\\\\"b c" d': ['p', r'a\\b c', 'd'],
  r'p "C:\dir\\" x': [
    'p',
    r'C:\dir'
        '\\',
    'x',
  ],
  'p "a""b" c': ['p', 'a"b', 'c'],
  'p """ a': ['p', '" a'],
  'p """" a': ['p', '"', 'a'],
  'p é "日 本" 😀': ['p', 'é', '日 本', '😀'],
};

/// The bytes up to the zero at [address].
String _text(int address) {
  final at = Pointer<Uint8>.fromAddress(address);
  var length = 0;
  while (at[length] != 0) {
    length++;
  }
  return utf8.decode(at.asTypedList(length));
}

LirFunction _returnsZero(Declaration id) {
  final f = WordBuilder(id), b = f.block(2);
  b.end = Return(b.number(0));
  return f.finish();
}

void main() {
  test('a program and its services import nothing of a C runtime', () {
    const main = Declaration(library: 'test', name: 'main');
    final externals = [
      for (final d in const WindowsServices().calls.keys)
        if (!d.name.startsWith('dartc.') && d.library == 'windows') d.name,
      // What the code of a program calls of a C library.
      'strcmp',
      'strlen',
    ];
    final start = startWindows(main, readsArguments: true);
    final object = NativeObject(
      compile(.x64, [start, _returnsZero(main)]),
      externals: externals,
    );
    final image = latin1.decode(
      linkPe(object, .x64, entry: start.declaration.name).bytes,
    );
    expect(image, contains('GetCommandLineW'));
    expect(image, contains('ntdll.dll'));
    expect(image, isNot(contains('api-ms-win-crt')));
  });

  test('a command line has the arguments of the C runtime', () {
    final work = Directory.systemTemp.createTempSync('dartc_windows');
    addTearDown(() => work.deleteSync(recursive: true));
    final split = splitWindowsArguments();
    final file = File('${work.path}${Platform.pathSeparator}split.dll')
      ..writeAsBytesSync(
        linkPeLibrary(
          NativeObject(
            compile(thisMachine, [split]),
            exports: {'split': split.declaration.name},
          ),
          thisMachine,
          name: 'split.dll',
        ),
      );
    final library = DynamicLibrary.open(file.path);
    addTearDown(library.close);
    final run = library
        .lookupFunction<
          Int64 Function(Pointer<Uint8>, Pointer<Int64>),
          int Function(Pointer<Uint8>, Pointer<Int64>)
        >('split');
    final allocate = DynamicLibrary.open('kernel32.dll')
        .lookupFunction<
          Pointer<Uint8> Function(IntPtr, IntPtr, Uint32, Uint32),
          Pointer<Uint8> Function(int, int, int, int)
        >('VirtualAlloc');
    final line = allocate(0, 8192, 0x3000, 4);
    final vector = Pointer<Int64>.fromAddress(line.address + 4096);
    for (final MapEntry(key: given, value: expected) in _lines.entries) {
      final bytes = utf8.encode(given);
      line.asTypedList(bytes.length + 1)
        ..setAll(0, bytes)
        ..[bytes.length] = 0;
      final count = run(line, vector);
      expect(
        [for (var i = 0; i < count; i++) _text(vector[i])],
        expected,
        reason: given,
      );
    }
  }, testOn: 'windows');
}
