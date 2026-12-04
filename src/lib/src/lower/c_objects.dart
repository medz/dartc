import 'package:dartc_compiler/heap.dart' show CObjectCopy, MessageCopies;
import 'package:dartc_compiler/lir.dart';

import 'code.dart';
import 'system.dart';

/// The bytes of a `Dart_CObject`.
const cObjectBytes = 48;

// Copies of `Dart_CObject`s, which `dart:isolate` reads and native ports give
// to their handlers, are laid out as [CObjectCopy] and [MessageCopies] say.
const _objectBytes = cObjectBytes;

// Kinds of `Dart_CObject`, and what they are while they are copied, which no
// kind is.
const _string = 5, _array = 6, _typedData = 7, _externalTypedData = 8;
const _nativePointer = 11, _unmodifiableExternal = 13, _visited = 0x40000000;

/// How far the lengths of each kind of typed data are shifted to be bytes.
const _shiftsSymbol = '.elementShifts';
const _shifts = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 2, 3, 4, 4, 4, 0];

/// Copies an object and what it refers to, given the copies of a message.
const copyCObjectSymbol = '.copyCObject';
final copyCObjectSignature = LirSignature([.ptr, .ptr], .ptr);
const _copy = copyCObjectSymbol,
    _textSize = '.utf8Size',
    _check = '.checkCObject';
final _copySignature = copyCObjectSignature;

/// The data that copying needs.
List<LirData> cObjectData() => [LirData(_shiftsSymbol, _shifts)];

/// The functions that copy.
List<LirFunction> cObjectFunctions() => [
  _copyCObject(),
  _checkCObject(),
  _utf8Size(),
];

/// Lets the copies of [copies] point to the copies of what they point to, so
/// that they are `Dart_CObject`s that handlers of native ports can read.
void pointToCopies(Code code, LirValue copies) {
  final last = code.load(.ptr, copies, MessageCopies.last);
  code.whileNotZero(last, (copy) {
    final kind = code.load(.i32, copy);
    final copied = code.load(.ptr, copy, CObjectCopy.copied);
    for (final (what, offset) in [
      (_string, 8),
      (_array, 16),
      (_typedData, 24),
    ]) {
      code.when(code.compare(.eq, kind, code.number(what)), () {
        code.store(.ptr, copy, copied, offset);
      });
    }
    return code.load(.ptr, copy, CObjectCopy.before);
  });
}

/// Puts back what copying changed in the objects that were copied.
void restoreCopied(Code code, LirValue copies) {
  final last = code.load(.ptr, copies, MessageCopies.last);
  code.whileNotZero(last, (copy) {
    final source = code.load(.ptr, copy, CObjectCopy.source);
    code.add(callSystem('memcpy', [source, copy, code.number(_objectBytes)]));
    return code.load(.ptr, copy, CObjectCopy.before);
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
  final last = code.load(.ptr, copies, MessageCopies.last);
  code.whileNotZero(last, (copy) {
    if (wasPosted) _finalize(code, copy, delivered: delivered);
    code.add(callSystem('free', [code.load(.ptr, copy, CObjectCopy.copied)]));
    final before = code.load(.ptr, copy, CObjectCopy.before);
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
  final last = code.load(.ptr, copies, MessageCopies.last);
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
          ..store(.i64, copy, kind, CObjectCopy.source)
          ..store(.i32, copy, code.number(_typedData));
      });
    } else {
      final was = code.load(.i64, copy, CObjectCopy.source);
      final isHidden = code.binary(
        .and,
        code.compare(.eq, kind, code.number(_typedData)),
        isExternal(was),
      );
      code.when(isHidden, () => code.store(.i32, copy, was));
    }
    return code.load(.ptr, copy, CObjectCopy.before);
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
  final checked = code.add(Call(_check, LirSignature([.ptr], .i64), [object]));
  code.returnIf(code.compare(.eq, checked, zero), none);
  final copy = _allocate(code, code.number(CObjectCopy.bytes), none);
  code.add(callSystem('memcpy', [copy, object, code.number(_objectBytes)]));
  code
    ..store(.i64, copy, zero, CObjectCopy.copied)
    ..store(.ptr, copy, object, CObjectCopy.source)
    ..store(
      .ptr,
      copy,
      code.load(.ptr, copies, MessageCopies.last),
      CObjectCopy.before,
    )
    ..store(.ptr, copies, copy, MessageCopies.last)
    ..store(.i32, object, code.number(_visited))
    ..store(.ptr, object, copy, 8);
  code.when(code.compare(.eq, kind, code.number(_string)), () {
    final copied = _allocate(code, checked, none);
    code.add(callSystem('memcpy', [copied, code.load(.ptr, copy, 8), checked]));
    code.store(.ptr, copy, copied, CObjectCopy.copied);
  });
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
    code.store(.ptr, copy, copied, CObjectCopy.copied);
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
    code.store(.ptr, copy, copied, CObjectCopy.copied);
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

/// Zero for an invalid object, the byte count for a string, or one otherwise.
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
      Return(code.add(Call(_textSize, LirSignature([.ptr], .i64), [text]))),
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

/// The size including the terminating zero, or zero for an invalid string.
/// Native ports accept minimally encoded code points through U+10FFFF, including surrogates.
LirFunction _utf8Size() {
  final code = Code([.ptr]);
  final zero = code.number(0), one = code.number(1);
  final head = LirBlock([.ptr]);
  code.block.end(Jump(LirEdge(head, code.parameters)));
  code.blocks.add(head);
  code.block = head;
  final at = head.parameters.single;
  void advance(int width) =>
      code.block.end(Jump(LirEdge(head, [code.at(at, width)])));
  void continuation(int offset) {
    final top = code.binary(
      .and,
      code.load(.u8, at, offset),
      code.number(0xc0),
    );
    code.returnIf(code.compare(.ne, top, code.number(0x80)), zero);
  }

  final byte = code.load(.u8, at);
  code.leaveIf(code.compare(.eq, byte, zero), (code) {
    final size = code.binary(
      .sub,
      code.integer(at),
      code.integer(code.parameters.single),
    );
    code.block.end(Return(code.binary(.add, size, one)));
  });
  code.leaveIf(code.compare(.ult, byte, code.number(0x80)), (_) => advance(1));
  code.returnIf(code.compare(.ult, byte, code.number(0xc2)), zero);
  final second = code.load(.u8, at, 1);
  final tag = code.binary(.and, second, code.number(0xc0));
  code.returnIf(code.compare(.ne, tag, code.number(0x80)), zero);
  code.leaveIf(code.compare(.ult, byte, code.number(0xe0)), (_) => advance(2));
  final prefix = code.binary(
    .or,
    code.binary(.shl, byte, code.number(8)),
    second,
  );
  // E0 A0 starts the first code point requiring three bytes.
  code.returnIf(code.compare(.ult, prefix, code.number(0xe0a0)), zero);
  continuation(2);
  code.leaveIf(code.compare(.ult, byte, code.number(0xf0)), (_) => advance(3));
  // U+10000 and U+10FFFF start with F0 90 and F4 8F respectively.
  final offset = code.binary(.sub, prefix, code.number(0xf090));
  code.returnIf(code.compare(.ugt, offset, code.number(0xf48f - 0xf090)), zero);
  continuation(3);
  advance(4);
  return code.function(_textSize, LirSignature([.ptr], .i64));
}
