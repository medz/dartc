import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_aarch64/assembler.dart';
import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';
import 'package:test/test.dart';

void main() {
  if (!Platform.isLinux) return;

  test('kernel entry runs the ELF finalizer and preserves main status', () {
    final machine = switch (Abi.current()) {
      Abi.linuxArm64 => ElfMachine.arm64,
      Abi.linuxX64 => ElfMachine.x64,
      final other => throw UnsupportedError('$other'),
    };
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
        body('main', 'first', 23),
        body('finish', 'last', 42),
      ], finalizer: 'finish'),
      constants: {
        'first': Uint8List.fromList([65]),
        'last': Uint8List.fromList([66]),
      },
    );
    final image = linkLinuxCommand(
      object,
      machine,
      main: 'main',
      namesFunctions: false,
    );
    final dir = Directory.systemTemp.createTempSync('dartc-entry-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/app')..writeAsBytesSync(image.bytes);
    expect(Process.runSync('chmod', ['+x', file.path]).exitCode, 0);
    final result = Process.runSync(file.path, []);
    expect((result.exitCode, result.stdout, result.stderr), (23, 'AB', ''));
  });
}
