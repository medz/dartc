part of '../dartc_linux.dart';

/// Builds a Linux executable.
///
/// The entry passes the kernel's argc and argv to [main]. Only a command with
/// imports takes a finalizer from the dynamic loader. With [namesFunctions],
/// profilers find the name of every function. With [hasThreadWord], each thread
/// has a word of its own, which starts with zero. The loader gives it to every
/// thread of a command with imports. The entry of any other gives it to the
/// first thread, and whoever starts another thread sets it up there.
ByteImage linkLinuxCommand(
  NativeObject code,
  ElfMachine machine, {
  required String main,
  required bool namesFunctions,
  bool hasThreadWord = false,
  OverlayOutput? overlays,
}) {
  final init = _Entry(code, main, hasThreadWord: hasThreadWord);
  final image = code
      .including([
        Fragment.assembled(init.start, init.assemble(machine)),
      ], imports: init.hosted ? const [_libcStart] : const [])
      .forEntry(init.start);
  final result = _ElfImage(
    image,
    machine,
    .glibc,
    entry: init.start,
    initialization: init.hosted ? null : init,
    namesFunctions: namesFunctions,
    threadBytes: hasThreadWord ? 8 : 0,
  );
  lastPlaces = keepsPlaces && machine == ElfMachine.x64
      ? _Places(result)
      : null;
  overlays?.call(image, image.linkedOverlays(result.addresses));
  return result.build();
}

const _libcStart = '__libc_start_main';

void _keepArmStack(Arm64Assembler a) => a
  ..address(1, _linuxStack)
  ..addSigned(2, Arm64Assembler.stack, 0)
  ..store(2, 1, 0);

TextSection _armStart(String main, {required bool keepsStack}) {
  const sp = Arm64Assembler.stack;
  final a = Arm64Assembler();
  if (keepsStack) _keepArmStack(a);
  a
    ..constant(Arm64Assembler.frame, 0)
    ..constant(30, 0)
    ..mov(5, 0)
    ..load(1, sp, 0)
    ..addSigned(2, sp, 8)
    ..addSigned(6, sp, 0)
    ..address(0, main)
    ..constant(3, 0)
    ..constant(4, 0)
    ..call(_libcStart)
    ..breakpoint();
  return a.finish().text;
}

TextSection _x64Start(String main, {required bool keepsStack}) {
  const sp = X64Assembler.rsp, fp = X64Assembler.rbp;
  const cx = X64Assembler.rcx, dx = X64Assembler.rdx, r8 = X64Assembler.r8;
  final a = X64Assembler();
  if (keepsStack) a.store(sp, const Memory.relative(_linuxStack));
  a
    ..binary(.xor, fp, fp)
    ..mov(X64Assembler.r9, dx)
    ..pop(X64Assembler.rsi)
    ..mov(dx, sp)
    ..binaryImmediate(.and, sp, -16)
    ..push(X64Assembler.rax)
    ..push(sp) // The seventh argument is the stack end.
    ..binary(.xor, r8, r8)
    ..binary(.xor, cx, cx)
    ..lea(X64Assembler.rdi, Memory.relative(main))
    ..call(_libcStart)
    ..breakpoint();
  return a.finish().text;
}

final class _Places(final _ElfImage _image) implements LinkedPlaces {
  LinkedPlace _of(String part) {
    final ElfPart(:address, :offset) = _image.layout[part];
    return (address: address, offset: offset);
  }

  @override
  NativeObject get object => _image.code;
  @override
  late final Map<String, int> addresses = _image.addresses;
  @override
  late final LinkedPlace text = _of('text');
  @override
  late final LinkedPlace constants = _of('constants');
  @override
  late final LinkedPlace objects = _of('constObjects');
  @override
  late final LinkedPlace data = _of('data');

  /// The entry of the loader's table for each address that it fills in.
  late final _entries = () {
    final first = _image._imported.length + _image.code.copies.length;
    final at = _image.layout['rela'].offset;
    return {
      for (final (i, fixup) in _image._fixups.indexed)
        _image._fixupAddress(fixup):
            at + (first + i) * ElfHeaders.relocationBytes,
    };
  }();

  @override
  void setAddress(ByteData words, int address, int target) {
    if (_image._standalone) {
      final place = address < data.address ? objects : data;
      words.setUint64(address - place.address + place.offset, target, .little);
    } else {
      words.setUint64(_entries[address]! + 16, target, .little);
    }
  }

  @override
  void markAddresses(ByteData words, int start, int bytes, Set<int> wanted) {
    // The loader fills in all of them, with what does no harm.
    if (!_image._standalone) return;
    final relative = _image.layout['relative'];
    var from = 0;
    for (var at = relative.offset; at < relative.end; at += 8) {
      final word = words.getUint64(at, .little);
      if (word.isEven) {
        from = word + 8;
        continue;
      }
      if (from < start + bytes && from + 8 * _placesPerWord > start) {
        var bits = word >>> 1;
        for (var i = 0; i < _placesPerWord; i++) {
          final address = from + 8 * i;
          // The run can start with the first of these.
          if (address < start || address >= start + bytes) continue;
          bits = wanted.contains(address) ? bits | 1 << i : bits & ~(1 << i);
        }
        words.setUint64(at, bits << 1 | 1, .little);
      }
      from += 8 * _placesPerWord;
    }
  }
}
