import 'package:dartc/lir.dart';
import 'package:dartc/native.dart';

import 'c_objects.dart';
import 'code.dart';
import 'system.dart';
import 'system_calls.dart';

/// The ports that C can post to: a lock, the first of them and how many native
/// ports were made, each with the next one, its number and its inbox. `dart:isolate` keeps those of isolates,
/// and has the same layout. The inbox of a native port is tagged with 1.
const nativePortsSymbol = '.nativePorts';
const _portsBytes = 80, _firstPort = 64, _portsMade = 72;
const _nextPort = 0, _portNumber = 8, _portInbox = 16, _portBytes = 24;
const _native = 1;

// An inbox of `dart:isolate`: its lock, its first and last message, the end of
// the pipe that wakes its isolate, and its state.
const _first = 64, _last = 72, _writing = 88, _state = 96;
const _isOpen = 1, _isWoken = 2;

// The inbox of a native port: a lock, what waits for it to be signaled, its
// first and last message, its handler, its number and whether it is closed.
const _condition = 64, _nativeFirst = 128, _nativeLast = 136, _handler = 144;
const _number = 152, _closed = 160, _thread = 168, _nativeBytes = 176;

// A message in an inbox: the next one, the number of its port and its data.
const _messageBytes = 24, _messagePort = 8, _messageData = 16;

/// What tells data of messages from C apart from copies of objects.
const _fromC = 1;

/// The functions of C for ports, by their symbols, which `dart:ffi` gives out,
/// and the functions that do their work.
const nativePortEntries = {
  postCObjectSymbol: '.postCObjectWork',
  postIntegerSymbol: '.postIntegerWork',
  newNativePortSymbol: '.newNativePortWork',
  closeNativePortSymbol: '.closeNativePortWork',
};
const postCObjectSymbol = '.Dart_PostCObject';
const postIntegerSymbol = '.Dart_PostInteger';
const newNativePortSymbol = '.Dart_NewNativePort';
const closeNativePortSymbol = '.Dart_CloseNativePort';

const _post = '.postToPort', _worker = '.nativePortWorker';
final _postSignature = LirSignature([.i64, .ptr], .i64);
final _entrySignature = LirSignature([.ptr, .ptr]);

/// The data for ports that C can post to.
List<LirData> nativePortData(SystemCalls system) => [
  LirData(nativePortsSymbol, [
    for (var i = 0; i < _portsBytes; i++)
      i < 4 ? system.mutexSignature >> i * 8 & 255 : 0,
  ], writable: true),
  ...cObjectData(),
];

/// The functions for ports that C can post to.
List<LirFunction> nativePortFunctions() => [
  _postCObject(),
  _postInteger(),
  _newNativePort(),
  _closeNativePort(),
  _postToPort(),
  _makeNativePort(),
  _forgetNativePort(),
  _nativePortWorker(),
  ...cObjectFunctions(),
];

/// Calls of the functions of C, given the block of the call: [work] is given
/// the arguments in registers and gives the result.
LirFunction _entry(
  String symbol,
  LirValue Function(Code code, List<LirValue> words) work,
) {
  final code = Code(_entrySignature.parameters);
  final block = code.parameters.first;
  final words = [
    for (var i = 0; i < 3; i++) code.load(.i64, block, CallBlock.words + i * 8),
  ];
  final result = work(code, words);
  code.store(.i64, block, result, CallBlock.resultWords);
  code.block.end(Return());
  return code.function(nativePortEntries[symbol]!, _entrySignature);
}

LirFunction _postCObject() => _entry(postCObjectSymbol, (code, words) {
  final object = code.at(words[1]);
  return code.add(Call(_post, _postSignature, [words[0], object]));
});

/// Posts an integer, as `Dart_PostInteger` does.
LirFunction _postInteger() => _entry(postIntegerSymbol, (code, words) {
  // It is copied and restored as a whole.
  final object = code.add(callSystem('malloc', [code.number(cObjectBytes)]));
  code
    ..store(.i64, object, code.number(3))
    ..store(.i64, object, words[1], 8);
  final posted = code.add(Call(_post, _postSignature, [words[0], object]));
  code.add(callSystem('free', [object]));
  return posted;
});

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

  final found = _inboxOf(code, ports, port);
  code.leaveIf(code.compare(.eq, found, zero), fail);
  final isNative = code.binary(.and, found, code.number(_native));
  final inbox = code.binary(.sub, found, isNative);
  code.add(callSystem('pthread_mutex_lock', [code.at(inbox)]));
  void unlock(Code code) {
    code.add(callSystem('pthread_mutex_unlock', [code.at(inbox)]));
  }

  // A native port is open while C can post to it.
  final state = code.load(.i64, inbox, _state);
  final isOpen = code.binary(
    .or,
    isNative,
    code.binary(.and, state, code.number(_isOpen)),
  );
  code.leaveIf(code.compare(.eq, isOpen, zero), (code) {
    unlock(code);
    fail(code);
  });
  final copies = code.add(callSystem('malloc', [code.number(copiesBytes)]));
  code.store(.i64, copies, zero, messageCopies);
  final root = code.add(
    Call(copyCObjectSymbol, copyCObjectSignature, [object, copies]),
  );
  restoreCopied(code, copies);
  code.leaveIf(code.compare(.eq, code.integer(root), zero), (code) {
    freeCopies(code, copies);
    unlock(code);
    fail(code);
  });
  code.store(.ptr, copies, root, messageRoot);
  code.when(isNative, () {
    pointToCopies(code, copies);
    _add(code, inbox, _nativeFirst, _nativeLast, port, code.integer(copies));
    code.add(callSystem('pthread_cond_signal', [code.at(inbox, _condition)]));
  });
  code.when(code.compare(.eq, isNative, zero), () {
    final data = code.binary(.or, code.integer(copies), code.number(_fromC));
    _add(code, inbox, _first, _last, port, data);
    _wake(code, inbox, state);
  });
  unlock(code);
  code.add(callSystem('pthread_mutex_unlock', [ports]));
  code.block.end(Return(code.number(1)));
  return code.function(_post, _postSignature);
}

/// Makes a native port, as `Dart_NewNativePort` does, whose messages a thread
/// of its own gives to its handler one after the other. Gives its number, or 0
/// if there is no handler.
LirFunction _newNativePort() => _entry(newNativePortSymbol, (code, words) {
  final handler = words[1];
  return code.add(
    Call('.makeNativePort', LirSignature([.i64], .i64), [handler]),
  );
});

/// Closes a native port, as `Dart_CloseNativePort` does: C no longer posts to
/// it, and its thread ends once it has given the message it gives. Gives
/// whether there was such a port.
LirFunction _closeNativePort() => _entry(closeNativePortSymbol, (code, words) {
  return code.add(
    Call('.forgetNativePort', LirSignature([.i64], .i64), [words[0]]),
  );
});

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

/// Adds a message with [data] for [port] to [inbox], whose lock is held, at
/// the end of those whose first and last are at [first] and [last].
void _add(
  Code code,
  LirValue inbox,
  int first,
  int last,
  LirValue port,
  LirValue data,
) {
  final message = code.add(callSystem('malloc', [code.number(_messageBytes)]));
  code
    ..store(.i64, message, code.number(0))
    ..store(.i64, message, port, _messagePort)
    ..store(.i64, message, data, _messageData);
  final end = code.load(.i64, inbox, last);
  final none = code.compare(.eq, end, code.number(0));
  final start = code.integer(code.at(inbox, first));
  // The first message if there is none, else after the last.
  final change = code.binary(.mul, code.binary(.sub, start, end), none);
  code.store(.ptr, code.binary(.add, end, change), message);
  code.store(.ptr, inbox, message, last);
}

/// Wakes the isolate of [inbox], which has [state], unless it was woken.
void _wake(Code code, LirValue inbox, LirValue state) {
  final isWoken = code.binary(.and, state, code.number(_isWoken));
  code.when(code.compare(.eq, isWoken, code.number(0)), () {
    final woken = code.binary(.or, state, code.number(_isWoken));
    code.store(.i64, inbox, woken, _state);
    final file = code.load(.i64, inbox, _writing);
    final byte = code.at(inbox, _state);
    code.add(callSystem('write', [file, byte, code.number(1)]));
  });
}

/// The function `.makeNativePort`, which makes the inbox of a native port for
/// a handler, lets C post to it and starts its thread. Gives its number.
LirFunction _makeNativePort() {
  final code = Code([.i64]);
  final handler = code.parameters.single, zero = code.number(0);
  code.returnIf(code.compare(.eq, handler, zero), zero);
  final inbox = code.add(callSystem('malloc', [code.number(_nativeBytes)]));
  final none = code.at(zero);
  code
    ..add(callSystem('pthread_mutex_init', [inbox, none]))
    ..add(callSystem('pthread_cond_init', [code.at(inbox, _condition), none]))
    ..store(.i64, inbox, zero, _nativeFirst)
    ..store(.i64, inbox, zero, _nativeLast)
    ..store(.i64, inbox, handler, _handler)
    ..store(.i64, inbox, zero, _closed);
  final ports = code.add(SymbolAddress(nativePortsSymbol));
  code.add(callSystem('pthread_mutex_lock', [ports]));
  // Numbers of native ports differ while they are open, and differ from those
  // of isolates, which are random, but for chance. The count tells apart those
  // made at the same address.
  final made = code.load(.i64, ports, _portsMade);
  code.store(.i64, ports, code.binary(.add, made, code.number(1)), _portsMade);
  final count = code.binary(.and, made, code.number(0x3fff));
  final number = code.binary(
    .or,
    code.binary(.shl, count, code.number(48)),
    code.integer(inbox),
  );
  code.store(.i64, inbox, number, _number);
  final entry = code.add(callSystem('malloc', [code.number(_portBytes)]));
  final tagged = code.binary(.or, code.integer(inbox), code.number(_native));
  code
    ..store(.ptr, entry, code.load(.ptr, ports, _firstPort), _nextPort)
    ..store(.i64, entry, number, _portNumber)
    ..store(.i64, entry, tagged, _portInbox)
    ..store(.ptr, ports, entry, _firstPort)
    ..add(callSystem('pthread_mutex_unlock', [ports]));
  final thread = code.at(inbox, _thread);
  final worker = code.add(SymbolAddress(_worker));
  code
    ..add(callSystem('pthread_create', [thread, none, worker, inbox]))
    ..add(callSystem('pthread_detach', [code.load(.i64, thread)]));
  code.block.end(Return(number));
  return code.function('.makeNativePort', LirSignature([.i64], .i64));
}

/// The function `.forgetNativePort`, which lets C no longer post to a native
/// port and tells its thread to end. Gives whether there was such a port.
LirFunction _forgetNativePort() {
  final code = Code([.i64]);
  final number = code.parameters.single, zero = code.number(0);
  final ports = code.add(SymbolAddress(nativePortsSymbol));
  code.add(callSystem('pthread_mutex_lock', [ports]));
  final found = LirBlock([.ptr, .ptr]);
  // Where the entry is linked from, and the entry.
  code.whileNotZero(code.at(ports, _firstPort), (link) {
    final entry = code.load(.ptr, link);
    code.leaveIf(code.compare(.eq, code.integer(entry), zero), (code) {
      code.add(callSystem('pthread_mutex_unlock', [ports]));
      code.block.end(Return(zero));
    });
    final inbox = code.load(.i64, entry, _portInbox);
    final isIt = code.binary(
      .and,
      code.compare(.eq, code.load(.i64, entry, _portNumber), number),
      code.binary(.and, inbox, code.number(_native)),
    );
    code.leaveIf(isIt, (code) {
      code.block.end(Jump(LirEdge(found, [link, entry])));
    });
    return code.at(entry, _nextPort);
  });
  code.block.end(Unreachable());
  code.blocks.add(found);
  code.block = found;
  final [link, entry] = found.parameters;
  code.store(.ptr, link, code.load(.ptr, entry, _nextPort));
  final inbox = code.at(
    code.binary(.sub, code.load(.i64, entry, _portInbox), code.number(_native)),
  );
  code
    ..add(callSystem('free', [entry]))
    ..add(callSystem('pthread_mutex_lock', [inbox]))
    ..store(.i64, inbox, code.number(1), _closed)
    ..add(callSystem('pthread_cond_signal', [code.at(inbox, _condition)]))
    ..add(callSystem('pthread_mutex_unlock', [inbox]))
    ..add(callSystem('pthread_mutex_unlock', [ports]));
  code.block.end(Return(code.number(1)));
  return code.function('.forgetNativePort', LirSignature([.i64], .i64));
}

/// The thread of a native port, given its inbox: it gives each message to the
/// handler until the port is closed, then frees the inbox and what is left.
LirFunction _nativePortWorker() {
  final code = Code([.ptr]);
  final inbox = code.parameters.single, zero = code.number(0);
  final head = LirBlock();
  code.block.end(Jump(LirEdge(head)));
  code.blocks.add(head);
  code.block = head;
  code.add(callSystem('pthread_mutex_lock', [inbox]));
  final wait = LirBlock(), check = LirBlock();
  code.block.end(Jump(LirEdge(wait)));
  code.blocks.add(wait);
  code.block = wait;
  final idle = code.binary(
    .and,
    code.compare(.eq, code.load(.i64, inbox, _nativeFirst), zero),
    code.compare(.eq, code.load(.i64, inbox, _closed), zero),
  );
  code.when(idle, () {
    code.add(
      callSystem('pthread_cond_wait', [code.at(inbox, _condition), inbox]),
    );
  });
  code.block.end(Branch(idle, LirEdge(wait), LirEdge(check)));
  code.blocks.add(check);
  code.block = check;
  code.leaveIf(code.load(.i64, inbox, _closed), (code) {
    final first = code.load(.ptr, inbox, _nativeFirst);
    code.whileNotZero(first, (message) {
      final next = code.load(.ptr, message);
      final copies = code.load(.ptr, message, _messageData);
      freeCopies(code, copies, wasPosted: true);
      code.add(callSystem('free', [message]));
      return next;
    });
    code
      ..add(callSystem('pthread_mutex_unlock', [inbox]))
      ..add(callSystem('pthread_mutex_destroy', [inbox]))
      ..add(callSystem('pthread_cond_destroy', [code.at(inbox, _condition)]))
      ..add(callSystem('free', [inbox]));
    code.block.end(Return(code.at(zero)));
  });
  final message = code.load(.ptr, inbox, _nativeFirst);
  final next = code.load(.i64, message);
  code.store(.i64, inbox, next, _nativeFirst);
  code.when(code.compare(.eq, next, zero), () {
    code.store(.i64, inbox, zero, _nativeLast);
  });
  code.add(callSystem('pthread_mutex_unlock', [inbox]));
  final copies = code.load(.ptr, message, _messageData);
  final handler = code.load(.i64, inbox, _handler);
  final port = code.load(.i64, inbox, _number);
  final root = code.load(.ptr, copies, messageRoot);
  hideExternal(code, copies, hide: true);
  code.add(
    CallIndirect(code.at(handler), LirSignature([.i64, .ptr]), [port, root]),
  );
  hideExternal(code, copies, hide: false);
  freeCopies(code, copies, wasPosted: true, delivered: true);
  code.add(callSystem('free', [message]));
  code.block.end(Jump(LirEdge(head)));
  return code.function(_worker, LirSignature([.ptr], .ptr));
}
