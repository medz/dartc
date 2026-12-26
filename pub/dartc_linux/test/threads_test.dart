@Tags(['native'])
library;

import 'dart:ffi';
import 'dart:io';

import 'package:dartc_linux/dartc_linux.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_object/elf.dart';
import 'package:test/test.dart';

typedef _Start = Int64 Function(Pointer<Void>, Pointer<Void>, Pointer<Int64>);
typedef _Starts = int Function(Pointer<Void>, Pointer<Void>, Pointer<Int64>);

void main() {
  if (!Platform.isLinux) return;

  test('a thread that frees its stack leaves that memory alone', () async {
    final library = _library();
    final start = library.lookupFunction<_Start, _Starts>('start');
    final allocate = DynamicLibrary.process()
        .lookupFunction<
          Pointer<Void> Function(Size),
          Pointer<Void> Function(int)
        >('malloc');
    // The thread gets the end of its stack and a size that the kernel refuses,
    // so the memory stays for a look at what the kernel writes there.
    const bytes = 1 << 16;
    final stack = allocate(bytes);
    final end = Pointer<Void>.fromAddress(stack.address + bytes - 64 & -64);
    final word = Pointer<Int64>.fromAddress(end.address - bytes ~/ 2)
      ..value = 0;
    final thread = start(library.lookup('end'), end, word);
    expect(thread, greaterThan(0));
    final task = Directory('/proc/self/task/$thread');
    while (task.existsSync()) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    expect(word.value, thread);
  });
}

DynamicLibrary _library() {
  final machine = switch (Abi.current()) {
    Abi.linuxArm64 => ElfMachine.arm64,
    Abi.linuxX64 => ElfMachine.x64,
    final other => throw UnsupportedError('$other'),
  };
  final object = NativeObject(
    TextSection.assemble([
      linuxLeaf(machine, 'linux.clone', 'clone')!,
      linuxLeaf(machine, 'linux.endThread', 'leave')!,
    ]),
    exports: {'start': 'clone', 'end': 'leave'},
  );
  final dir = Directory.systemTemp.createTempSync('dartc-threads-');
  addTearDown(() => dir.deleteSync(recursive: true));
  final file = File('${dir.path}/threads.so')
    ..writeAsBytesSync(
      linkElfLibrary(object, machine, .glibc, name: 'threads.so'),
    );
  final library = DynamicLibrary.open(file.path);
  addTearDown(library.close);
  return library;
}
