import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_aarch64/assembler.dart';
import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

// Follow one read-only pointer and a slot in the zero-filled data tail.
// A caller supplying its own entry owns the stack and the exit callback.
// Its symbols may also match the linker's preferred names for the entry
// and relocation table. They must still resolve to the caller's data.
Fragment _rawEntry(ElfMachine machine) {
  if (machine == .arm64) {
    final a = Arm64Assembler()
      ..mov(19, 0)
      ..address(1, '.linux.relative')
      ..load(1, 1, 0)
      ..load(1, 1, 120)
      ..callRegister(1)
      ..callRegister(19)
      ..load(0, Arm64Assembler.stack, 0)
      ..constant(8, 94)
      ..supervisorCall()
      ..breakpoint();
    return Fragment.assembled('.linuxInit', a.finish().text);
  }
  const ax = X64Assembler.rax, bx = X64Assembler.rbx;
  final a = X64Assembler()
    ..mov(bx, X64Assembler.rdx)
    ..load(ax, Memory.relative('.linux.relative'))
    ..load(ax, Memory(ax, offset: 120))
    ..callRegister(ax)
    ..callRegister(bx)
    ..load(X64Assembler.rdi, Memory(X64Assembler.rsp))
    ..constant(ax, 231)
    ..syscall()
    ..breakpoint();
  return Fragment.assembled('.linuxInit', a.finish().text);
}

Uint8List _command(ElfMachine machine, {bool raw = false}) {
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
      if (raw) _rawEntry(machine),
      body('.linuxEntry', '.linux.base', 23),
      body('finish', '.linux.sealTo', 42),
    ]),
    finalizer: 'finish',
    objects: {
      if (raw) ...{
        '.linux.relative': DataFragment(Uint8List(8), const {
          0: '.linux.sealFrom',
        }, writable: false),
        '.linux.sealFrom': DataFragment(Uint8List(128), const {
          120: '.linuxEntry',
        }, writable: true),
      },
    },
    constants: {
      '.linux.base': Uint8List.fromList([65]),
      '.linux.sealTo': Uint8List.fromList([66]),
    },
  );
  if (raw) return linkElf(object, machine, entry: '.linuxInit').bytes;
  return linkLinuxCommand(
    object,
    machine,
    main: '.linuxEntry',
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

  if (!Platform.isLinux) return;
  final machine = switch (Abi.current()) {
    Abi.linuxArm64 => ElfMachine.arm64,
    Abi.linuxX64 => ElfMachine.x64,
    final other => throw UnsupportedError('$other'),
  };
  for (final (raw, label, status) in [
    (false, 'command entry finalizes once and preserves main status', 23),
    (true, 'caller entry receives both pointers, argc and the finalizer', 3),
  ]) {
    test(label, () {
      final dir = Directory.systemTemp.createTempSync('dartc-entry-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/app')
        ..writeAsBytesSync(_command(machine, raw: raw));
      expect(Process.runSync('chmod', ['+x', file.path]).exitCode, 0);
      final result = Process.runSync(file.path, ['one', 'two']);
      expect(
        (result.exitCode, result.stdout, result.stderr),
        (status, 'AB', ''),
      );
    });
  }
}
