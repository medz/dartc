import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_aarch64/assembler.dart';
import 'package:dartc_isa/dartc_isa.dart' show CodeLabel;
import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

// The symbols match the linker's preferred names for its own. They must still
// resolve to these.
Uint8List _command(ElfMachine machine) {
  // Both routines write one byte and leave different results in the
  // native return register. The order and exit code are observable.
  Fragment body(String name, String marker, int status) {
    if (machine == .arm64) {
      final a = Arm64Assembler()
        ..constant(0, 1)
        ..address(1, marker)
        ..constant(2, 1)
        ..constant(8, 64)
        ..supervisorCall()
        ..constant(0, status)
        ..ret();
      return Fragment.assembled(name, a.finish().text);
    }
    final a = X64Assembler()
      ..constant(X64Assembler.rdi, 1)
      ..lea(X64Assembler.rsi, Memory.relative(marker))
      ..constant(X64Assembler.rdx, 1)
      ..constant(X64Assembler.rax, 1)
      ..syscall()
      ..constant(X64Assembler.rax, status)
      ..ret();
    return Fragment.assembled(name, a.finish().text);
  }

  final object = NativeObject(
    TextSection.assemble([
      body('.linuxEntry', '.linux.base', 23),
      body('finish', '.linux.sealTo', 42),
    ]),
    finalizer: 'finish',
    objects: {
      '.linux.relative': DataFragment(Uint8List(8), const {
        0: '.linux.sealFrom',
      }, writable: false),
      '.linux.sealFrom': DataFragment(Uint8List(128), const {
        120: '.linuxEntry',
      }, writable: true),
    },
    constants: {
      '.linux.base': Uint8List.fromList([65]),
      '.linux.sealTo': Uint8List.fromList([66]),
    },
  );
  return linkLinuxCommand(
    object,
    machine,
    main: '.linuxEntry',
    namesFunctions: false,
  ).bytes;
}

/// The words of `table` and `fixed` that hold the address of `mark`. A word
/// of bits tells of the 63 words after an address, and the next of 63 more.
const _held = (table: [0, 1, 2, 63, 64, 65, 130, 199], fixed: [0, 5]);

/// A command that exits with zero if the entry left the address of `mark` in
/// each word of [_held], and nothing in the others.
Uint8List _addresses(ElfMachine machine) {
  const words = 200;
  final places = [
    for (var i = 0; i < words; i++) ('table', i, _held.table.contains(i)),
    for (var i = 0; i < 8; i++) ('fixed', i, _held.fixed.contains(i)),
  ];
  final TextSection text;
  if (machine == .arm64) {
    final a = Arm64Assembler();
    final wrong = CodeLabel();
    a
      ..address(3, 'mark')
      ..constant(4, 0);
    for (final (section, i, held) in places) {
      a
        ..address(1, section)
        ..load(2, 1, 8 * i)
        ..cmp(2, held ? 3 : 4)
        ..jumpIf(.ne, wrong);
    }
    a
      ..constant(0, 0)
      ..ret()
      ..bind(wrong)
      ..constant(0, 1)
      ..ret();
    text = a.finish().text;
  } else {
    const ax = X64Assembler.rax, cx = X64Assembler.rcx, dx = X64Assembler.rdx;
    final a = X64Assembler();
    final wrong = CodeLabel();
    a
      ..lea(cx, Memory.relative('mark'))
      ..constant(dx, 0);
    for (final (section, i, held) in places) {
      a
        ..compare(held ? cx : dx, Memory.relative(section, 8 * i))
        ..jumpIf(.notEqual, wrong);
    }
    a
      ..constant(ax, 0)
      ..ret()
      ..bind(wrong)
      ..constant(ax, 1)
      ..ret();
    text = a.finish().text;
  }
  Map<int, String> marks(List<int> held) => {
    for (final i in held) 8 * i: 'mark',
  };
  final object = NativeObject(
    TextSection.assemble([Fragment.assembled('main', text)]),
    objects: {
      'table': DataFragment(
        Uint8List(8 * words),
        marks(_held.table),
        writable: true,
      ),
      'fixed': DataFragment(Uint8List(64), marks(_held.fixed), writable: false),
    },
    constants: {
      'mark': Uint8List.fromList([65]),
    },
  );
  return linkLinuxCommand(
    object,
    machine,
    main: 'main',
    namesFunctions: false,
  ).bytes;
}

void main() {
  for (final machine in ElfMachine.values) {
    test('the $machine entry lies in executable text without a loader', () {
      // Read ELF64 e_entry and the program headers as the kernel would.
      final file = ByteData.sublistView(_command(machine));
      int word(int at) => file.getUint32(at, Endian.little);
      int address(int at) => file.getUint64(at, Endian.little);
      final entry = address(24);
      final count = file.getUint16(56, Endian.little);
      final stride = file.getUint16(54, Endian.little);
      var executable = false;
      for (var i = 0; i < count; i++) {
        final at = address(32) + i * stride;
        final type = word(at);
        expect(type, isNot(anyOf(2, 3))); // PT_DYNAMIC, PT_INTERP
        if (type != 1) continue;
        final start = address(at + 16);
        if (start <= entry && entry < start + address(at + 32)) {
          expect(word(at + 4), 5); // PF_R | PF_X
          executable = true;
        }
      }
      expect(executable, isTrue);
    });
  }

  test('a loader takes an address that no word boundary precedes', () {
    final object = NativeObject(
      TextSection.assemble([
        Fragment.assembled(
          'main',
          (X64Assembler()
                ..call('getpid')
                ..ret())
              .finish()
              .text,
        ),
      ]),
      objects: {
        'packed': DataFragment(Uint8List(16), const {
          1: 'main',
        }, writable: true),
      },
      externals: const ['getpid'],
    );
    final image = linkLinuxCommand(
      object,
      .x64,
      main: 'main',
      namesFunctions: false,
    ).bytes;
    expect(image, isNotEmpty);
  });

  if (!Platform.isLinux) return;
  final machine = switch (Abi.current()) {
    Abi.linuxArm64 => ElfMachine.arm64,
    Abi.linuxX64 => ElfMachine.x64,
    final other => throw UnsupportedError('$other'),
  };
  test('the entry finalizes once and preserves the status of main', () {
    final dir = Directory.systemTemp.createTempSync('dartc-entry-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/app')..writeAsBytesSync(_command(machine));
    expect(Process.runSync('chmod', ['+x', file.path]).exitCode, 0);
    final result = Process.runSync(file.path, ['one', 'two']);
    expect((result.exitCode, result.stdout, result.stderr), (23, 'AB', ''));
  });

  test('the entry puts addresses where the image holds them', () {
    final dir = Directory.systemTemp.createTempSync('dartc-entry-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/app')..writeAsBytesSync(_addresses(machine));
    expect(Process.runSync('chmod', ['+x', file.path]).exitCode, 0);
    final result = Process.runSync(file.path, const []);
    expect((result.exitCode, result.stdout, result.stderr), (0, '', ''));
  });
}
