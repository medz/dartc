import 'package:dartc/lir.dart';
import 'package:dartc/native.dart';

import 'code.dart';
import 'system.dart';
import 'system_calls.dart';

/// The ports that C can post to: a lock and the first of them, each with the
/// next one, its number and the inbox of its isolate. `dart:isolate` keeps
/// them, and has the same layout.
const nativePortsSymbol = '.nativePorts';
const _portsBytes = 72, _firstPort = 64;
const _nextPort = 0, _portNumber = 8, _portInbox = 16;

// An inbox of `dart:isolate`: its lock, its first and last message, the end of
// the pipe that wakes its isolate, and its state.
const _first = 64, _last = 72, _writing = 88, _state = 96;
const _isOpen = 1, _isWoken = 2;

// A message in an inbox: the next one, the number of its port and its data.
const _messageBytes = 24, _messagePort = 8, _messageData = 16;

/// What tells data of messages from C apart from copies of objects.
const _fromC = 1;

// A copy of a `Dart_CObject`, which `dart:isolate` reads: its bytes, the copy
// of what it points to, where it was and the copy made before.
const _objectBytes = 48, _copied = 48, _source = 56, _before = 64;
const _copySize = 72;

// The copies of a message: the last one made, and that of the object posted.
const _messageCopies = 0, _root = 8, _copiesBytes = 16;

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

const _post = '.postToPort', _copy = '.copyCObject', _isText = '.isUtf8';
const _check = '.checkCObject';

/// The data that posting from C needs.
List<LirData> nativePortData(SystemCalls system) => [
  LirData(nativePortsSymbol, [
    for (var i = 0; i < _portsBytes; i++)
      i < 4 ? system.mutexSignature >> i * 8 & 255 : 0,
  ], writable: true),
  LirData(_shiftsSymbol, _shifts),
  LirData(_leastSymbol, [
    for (final least in _least)
      for (var i = 0; i < 8; i++) least >> i * 8 & 255,
  ]),
];

/// The functions for `Dart_PostCObject`, which [postCObjectEntrySymbol] is.
List<LirFunction> nativePortFunctions() => [
  _entry(),
  _postToPort(),
  _copyCObject(),
  _checkCObject(),
  _isUtf8(),
];

final _postSignature = LirSignature([.i64, .ptr], .i64);
final _copySignature = LirSignature([.ptr, .ptr], .ptr);

/// Takes the port and the object from the block of the call, and gives
/// whether the object was posted.
LirFunction _entry() {
  final code = Code([.ptr, .ptr]);
  final block = code.parameters.first;
  final port = code.load(.i64, block, CallBlock.words);
  final object = code.load(.ptr, block, CallBlock.words + 8);
  final posted = code.add(Call(_post, _postSignature, [port, object]));
  code.store(.i64, block, posted, CallBlock.resultWords);
  code.block.end(Return());
  return code.function(postCObjectEntrySymbol, LirSignature([.ptr, .ptr]));
}

/// Gives a copy of an object to the inbox that has a port, if there is such a
/// port and the object can be posted. Gives whether it did.
///
/// The lock of the ports is held throughout, so their inboxes stay where they
/// are, and that of the inbox while it is checked that it is open and the
/// message is added.
LirFunction _postToPort() {
  final code = Code(_postSignature.parameters);
  final [port, object] = code.parameters;
  final ports = code.add(SymbolAddress(nativePortsSymbol));
  final zero = code.number(0);
  code.add(callSystem('pthread_mutex_lock', [ports]));
  void fail(Code code) {
    code.add(callSystem('pthread_mutex_unlock', [ports]));
    code.block.end(Return(zero));
  }

  final inbox = _inboxOf(code, ports, port);
  code.leaveIf(code.compare(.eq, inbox, zero), fail);
  code.add(callSystem('pthread_mutex_lock', [code.at(inbox)]));
  final state = code.load(.i64, inbox, _state);
  final isOpen = code.binary(.and, state, code.number(_isOpen));
  code.leaveIf(code.compare(.eq, isOpen, zero), (code) {
    code.add(callSystem('pthread_mutex_unlock', [code.at(inbox)]));
    fail(code);
  });
  final copies = code.add(callSystem('malloc', [code.number(_copiesBytes)]));
  code.store(.i64, copies, zero, _messageCopies);
  final root = code.add(Call(_copy, _copySignature, [object, copies]));
  _restore(code, copies);
  code.leaveIf(code.compare(.eq, code.integer(root), zero), (code) {
    _free(code, copies);
    code.add(callSystem('pthread_mutex_unlock', [code.at(inbox)]));
    fail(code);
  });
  code.store(.ptr, copies, root, _root);
  final data = code.binary(.or, code.integer(copies), code.number(_fromC));
  _give(code, inbox, state, port, data);
  code.add(callSystem('pthread_mutex_unlock', [code.at(inbox)]));
  code.add(callSystem('pthread_mutex_unlock', [ports]));
  code.block.end(Return(code.number(1)));
  return code.function(_post, _postSignature);
}

/// The inbox that has [port], or 0.
LirValue _inboxOf(Code code, LirValue ports, LirValue port) {
  final found = LirBlock([.i64]);
  final first = code.load(.ptr, ports, _firstPort);
  code.whileNotZero(first, (entry) {
    final number = code.load(.i64, entry, _portNumber);
    code.leaveIf(code.compare(.eq, number, port), (code) {
      final inbox = code.load(.i64, entry, _portInbox);
      code.block.end(Jump(LirEdge(found, [inbox])));
    });
    return code.load(.ptr, entry, _nextPort);
  });
  code.block.end(Jump(LirEdge(found, [code.number(0)])));
  code.blocks.add(found);
  code.block = found;
  return found.parameters.single;
}

/// Puts back what copying changed in the objects that were copied.
void _restore(Code code, LirValue copies) {
  final last = code.load(.ptr, copies, _messageCopies);
  code.whileNotZero(last, (copy) {
    final source = code.load(.ptr, copy, _source);
    code.add(callSystem('memcpy', [source, copy, code.number(_objectBytes)]));
    return code.load(.ptr, copy, _before);
  });
}

/// Frees [copies], and the copies it has.
void _free(Code code, LirValue copies) {
  final last = code.load(.ptr, copies, _messageCopies);
  code.whileNotZero(last, (copy) {
    code.add(callSystem('free', [code.load(.ptr, copy, _copied)]));
    final before = code.load(.ptr, copy, _before);
    code.add(callSystem('free', [copy]));
    return before;
  });
  code.add(callSystem('free', [copies]));
}

/// Adds a message with [data] for [port] to [inbox], whose lock is held and
/// which has [state], and wakes its isolate.
void _give(
  Code code,
  LirValue inbox,
  LirValue state,
  LirValue port,
  LirValue data,
) {
  final message = code.add(callSystem('malloc', [code.number(_messageBytes)]));
  code
    ..store(.i64, message, code.number(0))
    ..store(.i64, message, port, _messagePort)
    ..store(.i64, message, data, _messageData);
  final last = code.load(.i64, inbox, _last);
  final none = code.compare(.eq, last, code.number(0));
  final first = code.integer(code.at(inbox, _first));
  // The first message of the inbox if there is none, else after the last.
  final change = code.binary(.mul, code.binary(.sub, first, last), none);
  final link = code.at(code.binary(.add, last, change));
  code.store(.ptr, link, message);
  code.store(.ptr, inbox, message, _last);
  final isWoken = code.binary(.and, state, code.number(_isWoken));
  code.when(code.compare(.eq, isWoken, code.number(0)), () {
    final woken = code.binary(.or, state, code.number(_isWoken));
    code.store(.i64, inbox, woken, _state);
    final file = code.load(.i64, inbox, _writing);
    final byte = code.at(inbox, _state);
    code.add(callSystem('write', [file, byte, code.number(1)]));
  });
}

/// Copies an object and what it refers to, once each, adding the copies to
/// those of a message. Gives 0 if it cannot be posted.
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
  final copy = code.add(callSystem('malloc', [code.number(_copySize)]));
  code.add(callSystem('memcpy', [copy, object, code.number(_objectBytes)]));
  code
    ..store(.i64, copy, zero, _copied)
    ..store(.ptr, copy, object, _source)
    ..store(.ptr, copy, code.load(.ptr, copies, _messageCopies), _before)
    ..store(.ptr, copies, copy, _messageCopies)
    ..store(.i32, object, code.number(_visited))
    ..store(.ptr, object, copy, 8);
  _copyString(code, kind, copy);
  _copyData(code, kind, copy);
  _copyArray(code, kind, copy, copies, none);
  code.block.end(Return(copy));
  return code.function(_copy, _copySignature);
}

void _copyString(Code code, LirValue kind, LirValue copy) {
  code.when(code.compare(.eq, kind, code.number(_string)), () {
    final text = code.load(.ptr, copy, 8);
    final length = code.add(callSystem('strlen', [text]));
    final bytes = code.binary(.add, length, code.number(1));
    final copied = code.add(callSystem('malloc', [bytes]));
    code.add(callSystem('memcpy', [copied, text, bytes]));
    code.store(.ptr, copy, copied, _copied);
  });
}

void _copyData(Code code, LirValue kind, LirValue copy) {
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
    final copied = code.add(callSystem('malloc', [size]));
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
    final copied = code.add(callSystem('malloc', [size]));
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
    code.block.end(Return(_hasLength(code, object, 8)));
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
    code.block.end(Return(_hasLength(code, object, 16)));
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

/// Whether the length at [offset] in [object] is not negative, and the address
/// after it is not 0 unless the length is.
LirValue _hasLength(Code code, LirValue object, int offset) {
  final zero = code.number(0);
  final length = code.load(.i64, object, offset);
  final values = code.load(.i64, object, offset + 8);
  final isEmpty = code.compare(.eq, length, zero);
  return code.binary(
    .and,
    code.compare(.ge, length, zero),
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
