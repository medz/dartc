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
  LinkedOutput? onLinked,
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
    isPlain: onLinked != null,
  );
  if (machine == ElfMachine.x64) {
    onLinked?.call((
      object: image,
      addresses: result.addresses,
      places: result._linkedPlaces,
    ));
  }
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

final class _Places({
  @override required final LinkedPlace text,
  @override required final LinkedPlace constants,
  @override required final LinkedPlace objects,
  @override required final LinkedPlace data,

  /// The bits that tell the program itself where addresses are, or null if the
  /// loader fills them in.
  required final ({int offset, int end})? _relative,

  /// The addresses that the loader fills in, in order, and the entry of its
  /// table for each.
  required final Int64List _filled,
  required final Int64List _entries,
}) implements LinkedPlaces {
  @override
  bool setNumber(ByteData words, int address, int number) {
    final (address: first, :offset, :bytes) = address < data.address
        ? objects
        : data;
    if (address < first || address + 8 > first + bytes) return false;
    words.setInt64(address - first + offset, number, .little);
    return true;
  }

  @override
  void setAddress(ByteData words, int address, int target) {
    if (_relative != null) {
      final place = address < data.address ? objects : data;
      words.setUint64(address - place.address + place.offset, target, .little);
    } else {
      var low = 0, high = _filled.length - 1;
      while (low < high) {
        final middle = (low + high) >> 1;
        _filled[middle] < address ? low = middle + 1 : high = middle;
      }
      words.setUint64(_entries[low] + 16, target, .little);
    }
  }

  @override
  void markAddresses(ByteData words, int start, int bytes, Set<int> wanted) {
    final relative = _relative;
    if (relative == null) {
      // The loader fills in all of them. The first word is no one's.
      for (final (i, address) in _filled.indexed) {
        if (address < start || address >= start + bytes) continue;
        if (!wanted.contains(address)) {
          words.setUint64(_entries[i], start, .little);
        }
      }
      return;
    }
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

extension on _ElfImage {
  _Places get _linkedPlaces {
    LinkedPlace place(String part) {
      final ElfPart(:address, :offset, :end) = layout[part];
      return (address: address, offset: offset, bytes: end - offset);
    }

    final filled = <(int, int)>[];
    if (!_standalone) {
      final first = layout['rela'].offset;
      var number = _imported.length + code.copies.length;
      for (final fixup in _fixups) {
        filled.add((
          _fixupAddress(fixup),
          first + number++ * ElfHeaders.relocationBytes,
        ));
      }
      filled.sort((a, b) => a.$1.compareTo(b.$1));
    }
    return _Places(
      text: place('text'),
      constants: place('constants'),
      objects: place('constObjects'),
      data: place('data'),
      relative: switch (_standalone ? layout['relative'] : null) {
        final part? => (offset: part.offset, end: part.end),
        null => null,
      },
      filled: .fromList([for (final (address, _) in filled) address]),
      entries: .fromList([for (final (_, entry) in filled) entry]),
    );
  }
}
