part of '../dartc_linux.dart';

/// How many words after the last place one word of bits tells of.
const _placesPerWord = 63;

/// Where a section holds addresses, for its ascending [offsets] of them, as
/// the RELR of the generic ABI tells it. An even word is the offset of one
/// such word. An odd word has, above its lowest bit, a bit for each of the
/// [_placesPerWord] words that follow those told of so far.
List<int> _addressPlaces(Iterable<int> offsets) {
  final sorted = offsets.toList()..sort();
  final words = <int>[];
  var i = 0;
  while (i < sorted.length) {
    final first = sorted[i++];
    if (first & 7 != 0) throw ImageError('An address at $first is unaligned.');
    words.add(first);
    for (var from = first + 8; ; from += 8 * _placesPerWord) {
      var bits = 0;
      while (i < sorted.length &&
          sorted[i] & 7 == 0 &&
          sorted[i] - from < 8 * _placesPerWord) {
        bits |= 1 << (sorted[i++] - from) ~/ 8;
      }
      if (bits == 0) break;
      words.add(bits << 1 | 1);
    }
  }
  return words;
}

/// Gives the first thread its word in [bytes] of the stack. The ABI puts it
/// after the two words of the system that the thread pointer points to.
void _armThreadWord(Arm64Assembler a, int bytes) {
  const sp = Arm64Assembler.stack;
  a
    ..addSigned(sp, sp, -bytes)
    ..constant(0, 0)
    ..store(0, sp, 16)
    ..addSigned(0, sp, 0)
    ..writeThreadPointer(0);
}

/// Pushes the word of the first thread. The ABI puts it before what the thread
/// pointer points to, which is the thread pointer itself.
void _x64ThreadWord(X64Assembler a) {
  const ax = X64Assembler.rax, di = X64Assembler.rdi, si = X64Assembler.rsi;
  a
    ..lea(si, const Memory(X64Assembler.rsp, offset: -8))
    ..push(si)
    ..constant(ax, 0)
    ..push(ax)
    ..constant(di, 0x1002) // ARCH_SET_FS
    ..constant(ax, 158) // arch_prctl
    ..syscall();
}

// An object can define any of the linker's preferred labels. Pick names
// independently from disjoint suffix sequences, before adding the entry.
final class _Entry(
  final NativeObject code,
  final String target, {
  required final bool hasThreadWord,
}) {
  /// How many words tell the entry of a command without imports where the
  /// image holds addresses. A loader takes them wherever they are.
  late final int count =
      _addressPlaces(code.readOnly.pointers.keys).length +
      _addressPlaces(code.data.pointers.keys).length;
  final bool seal = code.readOnly.bytes.isNotEmpty;
  bool get hosted => code.externals.isNotEmpty;

  late final start = unused('.linuxEntry');
  late final base = unused('.linux.base');
  late final relative = unused('.linux.relative');
  late final sealFrom = unused('.linux.sealFrom');
  late final sealTo = unused('.linux.sealTo');

  String unused(String preferred) {
    var name = preferred;
    var serial = 0;
    while (code.text.symbols.containsKey(name) ||
        code.constants.offsets.containsKey(name) ||
        code.readOnly.offsets.containsKey(name) ||
        code.data.offsets.containsKey(name) ||
        code.importNumbers.containsKey(name)) {
      name = '$preferred.${++serial}';
    }
    return name;
  }

  bool get keepsStack => code.data.offsets.containsKey(_linuxStack);

  TextSection assemble(ElfMachine machine) => switch ((hosted, machine)) {
    (true, .arm64) => _armStart(target, keepsStack: keepsStack),
    (true, .x64) => _x64Start(target, keepsStack: keepsStack),
    (false, .arm64) => _armEntry(),
    (false, .x64) => _x64Entry(),
  };

  /// The kernel enters with a 16-byte aligned stack. Every word that holds an
  /// address has the offset of its referent from the load address, and
  /// [_addressPlaces] tells where those words are.
  /// Seal the relocated constants before exposing any of them to Dart.
  TextSection _armEntry() {
    final finalizer = code.finalizer;
    const sp = Arm64Assembler.stack;
    final a = Arm64Assembler();
    if (keepsStack) _keepArmStack(a);
    if (count != 0) {
      final next = CodeLabel(), place = CodeLabel(), bit = CodeLabel();
      final skip = CodeLabel(), told = CodeLabel(), after = CodeLabel();
      a
        ..address(0, base)
        ..address(1, relative)
        ..constant(2, count)
        ..bind(next)
        ..load(3, 1, 0)
        ..andImmediate(6, 3, 1)
        ..jumpIfZero(6, place)
        ..mov(5, 4)
        ..bind(bit)
        ..lsrImmediate(3, 3, 1)
        ..jumpIfZero(3, told)
        ..andImmediate(6, 3, 1)
        ..jumpIfZero(6, skip)
        ..load(7, 5, 0)
        ..add(7, 7, 0)
        ..store(7, 5, 0)
        ..bind(skip)
        ..addSigned(5, 5, 8)
        ..jump(bit)
        ..bind(told)
        ..addSigned(4, 4, 8 * _placesPerWord)
        ..jump(after)
        ..bind(place)
        ..add(4, 0, 3)
        ..load(7, 4, 0)
        ..add(7, 7, 0)
        ..store(7, 4, 0)
        ..addSigned(4, 4, 8)
        ..bind(after)
        ..addSigned(1, 1, 8)
        ..addSigned(2, 2, -1)
        ..jumpIfZero(2, next, isZero: false);
    }
    if (seal) {
      final ready = CodeLabel();
      a
        ..address(0, sealFrom)
        ..address(1, sealTo)
        ..sub(1, 1, 0)
        ..constant(2, 1) // PROT_READ
        ..constant(8, _protect.arm64)
        ..supervisorCall()
        ..jumpIfZero(0, ready)
        ..breakpoint()
        ..bind(ready);
    }
    a.constant(Arm64Assembler.frame, 0);
    final below = hasThreadWord ? 32 : 0;
    if (hasThreadWord) _armThreadWord(a, below);
    a
      ..load(0, sp, below)
      ..addSigned(1, sp, below + 8)
      ..call(target);
    if (finalizer != null) {
      // There is no loader to run DT_FINI. x19 survives the final call.
      a
        ..mov(19, 0)
        ..call(finalizer)
        ..mov(0, 19);
    }
    a
      ..constant(8, _exitGroup.arm64)
      ..supervisorCall()
      ..breakpoint();
    return a.finish().text;
  }

  TextSection _x64Entry() {
    final finalizer = code.finalizer;
    const ax = X64Assembler.rax, cx = X64Assembler.rcx, dx = X64Assembler.rdx;
    const sp = X64Assembler.rsp, fp = X64Assembler.rbp;
    const di = X64Assembler.rdi, si = X64Assembler.rsi;
    final a = X64Assembler();
    if (keepsStack) a.store(sp, const Memory.relative(_linuxStack));
    if (count != 0) {
      const r8 = X64Assembler.r8;
      final next = CodeLabel(), place = CodeLabel(), bit = CodeLabel();
      final skip = CodeLabel(), told = CodeLabel(), after = CodeLabel();
      a
        ..lea(dx, Memory.relative(base))
        ..lea(si, Memory.relative(relative))
        ..constant(cx, count)
        ..bind(next)
        ..load(ax, Memory(si))
        ..testByteImmediate(ax, 1)
        ..jumpIf(.equal, place)
        ..mov(r8, di)
        ..bind(bit)
        ..shiftImmediate(.shr, ax, 1)
        ..jumpIf(.equal, told)
        ..testByteImmediate(ax, 1)
        ..jumpIf(.equal, skip)
        ..binaryAt(.add, Memory(r8), dx)
        ..bind(skip)
        ..binaryImmediate(.add, r8, 8)
        ..jump(bit)
        ..bind(told)
        ..binaryImmediate(.add, di, 8 * _placesPerWord)
        ..jump(after)
        ..bind(place)
        ..lea(di, Memory(dx, index: ax))
        ..binaryAt(.add, Memory(di), dx)
        ..binaryImmediate(.add, di, 8)
        ..bind(after)
        ..binaryImmediate(.add, si, 8)
        ..binaryImmediate(.sub, cx, 1)
        ..jumpIf(.notEqual, next);
    }
    if (seal) {
      final ready = CodeLabel();
      a
        ..lea(di, Memory.relative(sealFrom))
        ..lea(si, Memory.relative(sealTo))
        ..binary(.sub, si, di)
        ..constant(dx, 1) // PROT_READ
        ..constant(ax, _protect.x64)
        ..syscall()
        ..test(ax, ax)
        ..jumpIf(.equal, ready)
        ..breakpoint()
        ..bind(ready);
    }
    a.binary(.xor, fp, fp);
    final below = hasThreadWord ? 16 : 0;
    if (hasThreadWord) _x64ThreadWord(a);
    a
      ..load(di, Memory(sp, offset: below))
      ..lea(si, Memory(sp, offset: below + 8))
      ..call(target);
    if (finalizer != null) {
      // Preserve the status in a System V callee-saved register.
      a
        ..mov(X64Assembler.rbx, ax)
        ..call(finalizer);
    }
    a
      ..mov(di, finalizer == null ? ax : X64Assembler.rbx)
      ..constant(ax, _exitGroup.x64)
      ..syscall()
      ..breakpoint();
    return a.finish().text;
  }
}
