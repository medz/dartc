import 'package:dartc_compiler/lir.dart';

import 'code.dart';
import 'system.dart';

/// The bytes of a `Dart_CObject`.
const cObjectBytes = 48;

// Copies of `Dart_CObject`s, which `dart:isolate` reads and native ports give
// to their handlers: the bytes of each, the copy of what it points to, where
// it was and the copy made before.

const _objectBytes = cObjectBytes, _copied = 48, _source = 56, _before = 64;
const _copySize = 72;

/// The copies of a message: the last one made, and that of the object posted.
const messageCopies = 0, messageRoot = 8, copiesBytes = 16;

// Kinds of `Dart_CObject`, and what they are while they are copied, which no
// kind is.
const _string = 5, _array = 6, _typedData = 7, _externalTypedData = 8;
const _nativePointer = 11, _unmodifiableExternal = 13, _visited = 0x40000000;

/// How far the lengths of each kind of typed data are shifted to be bytes.
const _shiftsSymbol = '.elementShifts';
const _shifts = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 2, 3, 4, 4, 4, 0];

/// The least code point that UTF-8 encodes with that many bytes after the
/// first.
const _leastSymbol = '.utf8Least';
const _least = [0, 0x80, 0x800, 0x10000];

/// Copies an object and what it refers to, given the copies of a message.
const copyCObjectSymbol = '.copyCObject';
final copyCObjectSignature = LirSignature([.ptr, .ptr], .ptr);
const _copy = copyCObjectSymbol, _isText = '.isUtf8', _check = '.checkCObject';
final _copySignature = copyCObjectSignature;
const _messageCopies = messageCopies;

/// The data that copying needs.
List<LirData> cObjectData() => [
  LirData(_shiftsSymbol, _shifts),
  LirData(_leastSymbol, [
    for (final least in _least)
      for (var i = 0; i < 8; i++) least >> i * 8 & 255,
  ]),
];

/// The functions that copy.
List<LirFunction> cObjectFunctions() => [
  _copyCObject(),
  _checkCObject(),
  _isUtf8(),
];

/// Lets the copies of [copies] point to the copies of what they point to, so
/// that they are `Dart_CObject`s that handlers of native ports can read.
void pointToCopies(Code code, LirValue copies) {
  final last = code.load(.ptr, copies, _messageCopies);
  code.whileNotZero(last, (copy) {
    final kind = code.load(.i32, copy);
    final copied = code.load(.ptr, copy, _copied);
    for (final (what, offset) in [
      (_string, 8),
      (_array, 16),
      (_typedData, 24),
    ]) {
      code.when(code.compare(.eq, kind, code.number(what)), () {
        code.store(.ptr, copy, copied, offset);
      });
    }
    return code.load(.ptr, copy, _before);
  });
}

/// Puts back what copying changed in the objects that were copied.
void restoreCopied(Code code, LirValue copies) {
  final last = code.load(.ptr, copies, _messageCopies);
  code.whileNotZero(last, (copy) {
    final source = code.load(.ptr, copy, _source);
    code.add(callSystem('memcpy', [source, copy, code.number(_objectBytes)]));
    return code.load(.ptr, copy, _before);
  });
}

/// Frees [copies], and the copies it has.
///
/// Those that were posted are given up: the functions of C that external
/// typed data has are called, as the official runtime does once it has no use
/// for them, and those of native pointers too unless the copies were
/// [delivered].
void freeCopies(
  Code code,
  LirValue copies, {
  bool wasPosted = false,
  bool delivered = false,
}) {
  final last = code.load(.ptr, copies, _messageCopies);
  code.whileNotZero(last, (copy) {
    if (wasPosted) _finalize(code, copy, delivered: delivered);
    code.add(callSystem('free', [code.load(.ptr, copy, _copied)]));
    final before = code.load(.ptr, copy, _before);
    code.add(callSystem('free', [copy]));
    return before;
  });
  code.add(callSystem('free', [copies]));
}

/// Lets the external typed data of [copies] look like typed data while a
/// handler has them, if [hide], keeping their kind where they were, or lets
/// them be what they were again. So a handler that posts them on does not
/// give them up twice.
void hideExternal(Code code, LirValue copies, {required bool hide}) {
  final last = code.load(.ptr, copies, _messageCopies);
  code.whileNotZero(last, (copy) {
    LirValue isExternal(LirValue kind) => code.binary(
      .or,
      code.compare(.eq, kind, code.number(_externalTypedData)),
      code.compare(.eq, kind, code.number(_unmodifiableExternal)),
    );
    final kind = code.load(.i32, copy);
    if (hide) {
      code.when(isExternal(kind), () {
        code
          ..store(.i64, copy, kind, _source)
          ..store(.i32, copy, code.number(_typedData));
      });
    } else {
      final was = code.load(.i64, copy, _source);
      final isHidden = code.binary(
        .and,
        code.compare(.eq, kind, code.number(_typedData)),
        isExternal(was),
      );
      code.when(isHidden, () => code.store(.i32, copy, was));
    }
    return code.load(.ptr, copy, _before);
  });
}

/// Calls the function of C that [copy] has for what it points to, if it has
/// one.
void _finalize(Code code, LirValue copy, {required bool delivered}) {
  final kind = code.load(.i32, copy);
  void call(LirValue isKind, int function, int argument) {
    code.when(isKind, () {
      final callback = code.load(.i64, copy, function);
      code.when(callback, () {
        final none = code.add(Convert(.intToPtr, code.number(0)));
        code.add(
          CallIndirect(code.at(callback), LirSignature([.ptr, .ptr]), [
            none,
            code.load(.ptr, copy, argument),
          ]),
        );
      });
    });
  }

  final isExternal = code.binary(
    .or,
    code.compare(.eq, kind, code.number(_externalTypedData)),
    code.compare(.eq, kind, code.number(_unmodifiableExternal)),
  );
  // The callback and the peer.
  call(isExternal, 40, 32);
  if (!delivered) {
    // The callback and the pointer.
    call(code.compare(.eq, kind, code.number(_nativePointer)), 24, 8);
  }
}

/// Copies an object and what it refers to, once each, adding the copies to
/// those of a message. Gives 0 if it cannot be posted, or if there is no
/// memory to copy it.
///
/// Like the official runtime, it marks each object that it copies as visited,
/// keeping where its copy is in it. The copy has the bytes it had.
LirFunction _copyCObject() {
  final code = Code(_copySignature.parameters);
  final [object, copies] = code.parameters;
  final zero = code.number(0);
  final none = code.add(Convert(.intToPtr, zero));
  code.returnIf(code.compare(.eq, code.integer(object), zero), none);
  final kind = code.load(.i32, object);
  code.returnIf(
    code.compare(.eq, kind, code.number(_visited)),
    code.load(.ptr, object, 8),
  );
  final isGood = code.add(Call(_check, LirSignature([.ptr], .i64), [object]));
  code.returnIf(code.compare(.eq, isGood, zero), none);
  final copy = _allocate(code, code.number(_copySize), none);
  code.add(callSystem('memcpy', [copy, object, code.number(_objectBytes)]));
  code
    ..store(.i64, copy, zero, _copied)
    ..store(.ptr, copy, object, _source)
    ..store(.ptr, copy, code.load(.ptr, copies, _messageCopies), _before)
    ..store(.ptr, copies, copy, _messageCopies)
    ..store(.i32, object, code.number(_visited))
    ..store(.ptr, object, copy, 8);
  _copyString(code, kind, copy, none);
  _copyData(code, kind, copy, none);
  _copyArray(code, kind, copy, copies, none);
  code.block.end(Return(copy));
  return code.function(_copy, _copySignature);
}

/// Memory for [bytes], or else gives [none]: a message that there is no memory
/// to copy cannot be posted, and what was copied of it is put back and freed.
LirValue _allocate(Code code, LirValue bytes, LirValue none) {
  final address = code.add(callSystem('malloc', [bytes]));
  code.returnIf(code.compare(.eq, code.integer(address), code.number(0)), none);
  return address;
}

void _copyString(Code code, LirValue kind, LirValue copy, LirValue none) {
  code.when(code.compare(.eq, kind, code.number(_string)), () {
    final text = code.load(.ptr, copy, 8);
    final length = code.add(callSystem('strlen', [text]));
    final bytes = code.binary(.add, length, code.number(1));
    final copied = _allocate(code, bytes, none);
    code.add(callSystem('memcpy', [copied, text, bytes]));
    code.store(.ptr, copy, copied, _copied);
  });
}

void _copyData(Code code, LirValue kind, LirValue copy, LirValue none) {
  code.when(code.compare(.eq, kind, code.number(_typedData)), () {
    final shift = code.add(
      Load(
        .u8,
        code.add(SymbolAddress(_shiftsSymbol)),
        index: code.load(.i32, copy, 8),
      ),
    );
    final length = code.load(.i64, copy, 16);
    final bytes = code.binary(.shl, length, shift);
    // At least one, so that there is something to free.
    final size = code.binary(.or, bytes, code.number(1));
    final copied = _allocate(code, size, none);
    code.add(callSystem('memcpy', [copied, code.load(.ptr, copy, 24), bytes]));
    code.store(.ptr, copy, copied, _copied);
  });
}

void _copyArray(
  Code code,
  LirValue kind,
  LirValue copy,
  LirValue copies,
  LirValue none,
) {
  code.when(code.compare(.eq, kind, code.number(_array)), () {
    final length = code.load(.i64, copy, 8);
    final elements = code.load(.ptr, copy, 16);
    final eight = code.number(8);
    final size = code.binary(.or, code.binary(.mul, length, eight), eight);
    final copied = _allocate(code, size, none);
    code.store(.ptr, copy, copied, _copied);
    code.forEach(length, (index) {
      final offset = code.binary(.mul, index, eight);
      final element = code.add(Load(.ptr, elements, index: offset));
      final made = code.add(Call(_copy, _copySignature, [element, copies]));
      code.returnIf(
        code.compare(.eq, code.integer(made), code.number(0)),
        none,
      );
      code.add(Store(.ptr, copied, made, index: offset));
    });
  });
}

/// Whether an object can be posted, apart from what it refers to.
LirFunction _checkCObject() {
  final code = Code([.ptr]);
  final object = code.parameters.single;
  final zero = code.number(0), one = code.number(1);
  final kind = code.load(.i32, object);
  // Null, booleans, integers and doubles.
  code.returnIf(code.compare(.ule, kind, code.number(4)), one);
  code.leaveIf(code.compare(.eq, kind, code.number(_string)), (code) {
    final text = code.load(.ptr, object, 8);
    code.returnIf(code.compare(.eq, code.integer(text), zero), zero);
    code.block.end(
      Return(code.add(Call(_isText, LirSignature([.ptr], .i64), [text]))),
    );
  });
  code.leaveIf(code.compare(.eq, kind, code.number(_array)), (code) {
    // As many elements as the official runtime takes, of 8 bytes each.
    final most = code.number(_smiMax >> 3);
    code.block.end(Return(_hasLength(code, object, 8, most)));
  });
  final isData = code.binary(
    .or,
    code.compare(.eq, kind, code.number(_typedData)),
    code.binary(
      .or,
      code.compare(.eq, kind, code.number(_externalTypedData)),
      code.compare(.eq, kind, code.number(_unmodifiableExternal)),
    ),
  );
  code.leaveIf(isData, (code) {
    final type = code.load(.i32, object, 8);
    final isType = code.binary(
      .and,
      code.compare(.ge, type, one),
      code.compare(.le, type, code.number(14)),
    );
    code.returnIf(code.compare(.eq, isType, zero), zero);
    final shift = code.add(
      Load(.u8, code.add(SymbolAddress(_shiftsSymbol)), index: type),
    );
    final most = code.binary(.shr, code.number(_smiMax), shift);
    code.block.end(Return(_hasLength(code, object, 16, most)));
  });
  // Send ports, capabilities and native pointers.
  final isOther = code.binary(
    .and,
    code.compare(.ge, kind, code.number(9)),
    code.compare(.le, kind, code.number(_nativePointer)),
  );
  code.block.end(Return(isOther));
  return code.function(_check, LirSignature([.ptr], .i64));
}

/// The largest small integer of the official runtime, without compressed
/// pointers, by which it bounds the lengths of arrays and typed data.
const _smiMax = (1 << 62) - 1;

/// Whether the length at [offset] in [object] is from 0 to [most], and the
/// address after it is not 0 unless the length is. So the bytes of the
/// elements cannot be more than a word holds.
LirValue _hasLength(Code code, LirValue object, int offset, LirValue most) {
  final zero = code.number(0);
  final length = code.load(.i64, object, offset);
  final values = code.load(.i64, object, offset + 8);
  final isEmpty = code.compare(.eq, length, zero);
  return code.binary(
    .and,
    code.binary(
      .and,
      code.compare(.ge, length, zero),
      code.compare(.le, length, most),
    ),
    code.binary(.or, isEmpty, code.compare(.ne, values, zero)),
  );
}

/// Whether the bytes up to the first 0 at an address are UTF-8 that the
/// official runtime takes: with no more bytes than needed, and code points up
/// to U+10FFFF, surrogates included.
LirFunction _isUtf8() {
  final code = Code([.ptr]);
  final zero = code.number(0), one = code.number(1);
  final start = code.integer(code.parameters.single);
  code.whileNotZero(start, (at) {
    final byte = code.load(.u8, at);
    code.returnIf(code.compare(.eq, byte, zero), one);
    LirValue atLeast(int value) => code.compare(.uge, byte, code.number(value));
    // Bytes after the first, which is 0x80 to 0xbf only after another.
    final count = code.binary(
      .add,
      atLeast(0xc0),
      code.binary(.add, atLeast(0xe0), atLeast(0xf0)),
    );
    final isBad = code.binary(
      .or,
      atLeast(0xf8),
      code.binary(.and, atLeast(0x80), code.compare(.eq, count, zero)),
    );
    code.returnIf(isBad, zero);
    final mask = code.binary(.shr, code.number(0x7f), count);
    final first = code.binary(.and, byte, mask);
    final point = _following(code, at, count, first);
    code.returnIf(code.compare(.lt, point, zero), zero);
    final least = code.add(
      Load(
        .i64,
        code.add(SymbolAddress(_leastSymbol)),
        index: code.binary(.shl, count, code.number(3)),
      ),
    );
    final isOut = code.binary(
      .or,
      code.compare(.lt, point, least),
      code.compare(.gt, point, code.number(0x10ffff)),
    );
    code.returnIf(isOut, zero);
    return code.binary(.add, at, code.binary(.add, count, one));
  });
  // Addresses are not 0.
  code.block.end(Unreachable());
  return code.function(_isText, LirSignature([.ptr], .i64));
}

/// The code point of [first], the bits of the first byte at [at], and the
/// [count] bytes after it, or -1 if those are not 0x80 to 0xbf.
LirValue _following(Code code, LirValue at, LirValue count, LirValue first) {
  final done = LirBlock([.i64]);
  final head = LirBlock([.i64, .i64]), inside = LirBlock();
  code.block.end(Jump(LirEdge(head, [code.number(0), first])));
  code.blocks.addAll([head, inside]);
  code.block = head;
  final [index, point] = head.parameters;
  final more = code.compare(.lt, index, count);
  head.end(Branch(more, LirEdge(inside), LirEdge(done, [point])));
  code.block = inside;
  final next = code.binary(.add, index, code.number(1));
  final byte = code.load(.u8, code.binary(.add, at, next));
  final top = code.binary(.and, byte, code.number(0xc0));
  code.leaveIf(code.compare(.ne, top, code.number(0x80)), (code) {
    code.block.end(Jump(LirEdge(done, [code.number(-1)])));
  });
  final bits = code.binary(.and, byte, code.number(0x3f));
  final shifted = code.binary(.shl, point, code.number(6));
  code.block.end(Jump(LirEdge(head, [next, code.binary(.or, shifted, bits)])));
  code.blocks.add(done);
  code.block = done;
  return done.parameters.single;
}
