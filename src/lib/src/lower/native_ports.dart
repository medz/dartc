import 'package:dartc_compiler/heap.dart' show CallBlock;
import 'package:dartc_compiler/heap.dart'
    show
        Inbox,
        InboxMessage,
        MessageCopies,
        NativeInbox,
        NativePorts,
        PortEntry;
import 'package:dartc_compiler/lir.dart';

import 'c_objects.dart';
import 'code.dart';
import 'native_workers.dart';
import 'system.dart';
import 'system_calls.dart';

/// The ports that C can post to, laid out as [NativePorts] says. `dart:isolate`
/// keeps those of isolates there too.
const nativePortsSymbol = '.nativePorts';

/// The function of C that the collector calls for objects that C gave with a
/// finalizer: external typed data and weak and finalizable handles. It is
/// given what has the finalizer and its peer, and frees that.
const _handleFinalizer = '.dartcHandleFinalizer';

/// The functions of C for ports, by their symbols, which `dart:ffi` gives out,
/// and the functions that do their work.
const nativePortEntries = {
  postCObjectSymbol: '.postCObjectWork',
  postIntegerSymbol: '.postIntegerWork',
  newNativePortSymbol: '.newNativePortWork',
  closeNativePortSymbol: '.closeNativePortWork',
  _handleFinalizer: '.handleFinalizerWork',
};

/// The function that does the work of `Dart_NewConcurrentNativePort`.
const newConcurrentNativePortWork = '.newConcurrentNativePortWork';
const postCObjectSymbol = '.Dart_PostCObject';
const postIntegerSymbol = '.Dart_PostInteger';
const newNativePortSymbol = '.Dart_NewNativePort';
const closeNativePortSymbol = '.Dart_CloseNativePort';

const _post = '.postToPort';
final _postSignature = LirSignature([.i64, .ptr], .i64);
final _entrySignature = LirSignature([.ptr, .ptr]);

/// The port registry shared by isolates.
LirData portRegistry(SystemCalls system) => LirData(nativePortsSymbol, [
  for (var i = 0; i < NativePorts.bytes; i++)
    i < 4 ? system.mutexSignature >> i * 8 & 255 : 0,
], writable: true);

/// The data for ports that C can post to.
List<LirData> nativePortData() => [
  LirData(_noHandlerSymbol, _noHandler.codeUnits),
  ...cObjectData(),
];

/// The functions for ports that C can post to.
List<LirFunction> nativePortFunctions(SystemCalls system) => [
  _postCObject(),
  _postInteger(),
  _newNativePort(),
  _newConcurrentNativePort(),
  _closeNativePort(),
  _finalizeHandle(),
  _postToPort(system),
  _makeNativePort(),
  _forgetNativePort(),
  nativePortWorker(),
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
  return code.function(nativePortEntries[symbol] ?? symbol, _entrySignature);
}

/// Lets `dart:isolate` find the function at [_handleFinalizer].
void storeHandleFinalizer(Code code) {
  final ports = code.add(SymbolAddress(nativePortsSymbol));
  final function = code.add(SymbolAddress(_handleFinalizer));
  code.store(.ptr, ports, function, NativePorts.handleFinalizer);
}

/// Calls the finalizer of C that the block at the first argument has, with
/// its peer, and frees the block, as the official runtime calls finalizers of
/// handles, with no data of the group of isolates.
LirFunction _finalizeHandle() => _entry(_handleFinalizer, (code, words) {
  final token = code.at(words[0]);
  final callback = code.load(.ptr, token);
  final peer = code.load(.i64, token, 8);
  code
    ..add(callSystem('free', [token]))
    ..add(
      CallIndirect(callback, LirSignature([.i64, .i64]), [
        code.number(0),
        peer,
      ]),
    );
  return code.number(0);
});

LirFunction _postCObject() => _entry(postCObjectSymbol, (code, words) {
  final object = code.at(words[1]);
  return code.add(Call(_post, _postSignature, [words[0], object]));
});

/// Posts an integer, as `Dart_PostInteger` does.
LirFunction _postInteger() => _entry(postIntegerSymbol, (code, words) {
  // It is copied and restored as a whole.
  final object = code.add(callSystem('malloc', [code.number(cObjectBytes)]));
  code.leaveIf(code.compare(.eq, code.integer(object), code.number(0)), (code) {
    final block = code.parameters.first;
    code
      ..store(.i64, block, code.number(0), CallBlock.resultWords)
      ..block.end(Return());
  });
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
LirFunction _postToPort(SystemCalls system) {
  final code = Code(_postSignature.parameters);
  final [port, object] = code.parameters;
  storeHandleFinalizer(code);
  final ports = code.add(SymbolAddress(nativePortsSymbol));
  final zero = code.number(0);
  code.add(callSystem('pthread_mutex_lock', [ports]));
  void fail(Code code) {
    code.add(callSystem('pthread_mutex_unlock', [ports]));
    code.block.end(Return(zero));
  }

  final found = _inboxOf(code, ports, port);
  code.leaveIf(code.compare(.eq, found, zero), fail);
  final isNative = code.binary(.and, found, code.number(NativeInbox.tag));
  final inbox = code.binary(.sub, found, isNative);
  code.add(callSystem('pthread_mutex_lock', [code.at(inbox)]));
  void unlock(Code code) {
    code.add(callSystem('pthread_mutex_unlock', [code.at(inbox)]));
  }

  // A native port is open while C can post to it.
  final state = code.load(.i64, inbox, Inbox.state);
  final isOpen = code.binary(
    .or,
    isNative,
    code.binary(.and, state, code.number(Inbox.isOpen)),
  );
  code.leaveIf(code.compare(.eq, isOpen, zero), (code) {
    unlock(code);
    fail(code);
  });
  final copies = code.add(
    callSystem('malloc', [code.number(MessageCopies.bytes)]),
  );
  code.leaveIf(code.compare(.eq, code.integer(copies), zero), (code) {
    unlock(code);
    fail(code);
  });
  code.store(.i64, copies, zero, MessageCopies.last);
  final root = code.add(
    Call(copyCObjectSymbol, copyCObjectSignature, [object, copies]),
  );
  restoreCopied(code, copies);
  final message = code.add(
    callSystem('malloc', [code.number(InboxMessage.bytes)]),
  );
  final failed = code.binary(
    .or,
    code.compare(.eq, code.integer(root), zero),
    code.compare(.eq, code.integer(message), zero),
  );
  code.leaveIf(failed, (code) {
    code.add(callSystem('free', [message]));
    freeCopies(code, copies);
    unlock(code);
    fail(code);
  });
  code.store(.ptr, copies, root, MessageCopies.root);
  code.when(isNative, () {
    pointToCopies(code, copies);
    final data = code.integer(copies);
    _add(code, inbox, NativeInbox.first, NativeInbox.last, message, port, data);
    startWorker(code, inbox);
  });
  code.when(code.compare(.eq, isNative, zero), () {
    final data = code.binary(
      .or,
      code.integer(copies),
      code.number(InboxMessage.fromC),
    );
    _add(code, inbox, Inbox.first, Inbox.last, message, port, data);
    _wake(code, inbox, state, system);
  });
  unlock(code);
  code.add(callSystem('pthread_mutex_unlock', [ports]));
  code.block.end(Return(code.number(1)));
  return code.function(_post, _postSignature);
}

/// Makes a native port, as `Dart_NewNativePort` does, whose messages are
/// given to its handler one after the other. Gives its number, or 0 if there
/// is no handler.
LirFunction _newNativePort() => _entry(newNativePortSymbol, (code, words) {
  return _makePort(code, words[1], code.number(1));
});

/// Makes a native port, as `Dart_NewConcurrentNativePort` does, whose handler
/// is given up to as many messages at once as it says.
LirFunction _newConcurrentNativePort() =>
    _entry(newConcurrentNativePortWork, (code, words) {
      return _makePort(code, words[1], words[2]);
    });

LirValue _makePort(Code code, LirValue handler, LirValue workers) {
  final none = code.compare(.eq, handler, code.number(0));
  code.when(none, () {
    code.add(
      callSystem('write', [
        code.number(2),
        code.add(SymbolAddress(_noHandlerSymbol)),
        code.number(_noHandler.length),
      ]),
    );
  });
  return code.add(
    Call('.makeNativePort', LirSignature([.i64, .i64], .i64), [
      handler,
      workers,
    ]),
  );
}

/// What the official runtime writes for a native port without a handler.
const _noHandler =
    "Dart_NewConcurrentNativePort expects argument 'handler' to be non-null.\n";
const _noHandlerSymbol = '.noHandlerMessage';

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
  final first = code.load(.ptr, ports, NativePorts.first);
  code.whileNotZero(first, (entry) {
    final number = code.load(.i64, entry, PortEntry.number);
    code.leaveIf(code.compare(.eq, number, port), (code) {
      final inbox = code.load(.i64, entry, PortEntry.inbox);
      code.block.end(Jump(LirEdge(found, [inbox])));
    });
    return code.load(.ptr, entry, PortEntry.next);
  });
  code.block.end(Jump(LirEdge(found, [code.number(0)])));
  code.blocks.add(found);
  code.block = found;
  return found.parameters.single;
}

/// Adds [message], with [data] for [port], to [inbox], whose lock is held, at
/// the end of those whose first and last are at [first] and [last].
void _add(
  Code code,
  LirValue inbox,
  int first,
  int last,
  LirValue message,
  LirValue port,
  LirValue data,
) {
  code
    ..store(.i64, message, code.number(0))
    ..store(.i64, message, port, InboxMessage.port)
    ..store(.i64, message, data, InboxMessage.data);
  final end = code.load(.i64, inbox, last);
  final none = code.compare(.eq, end, code.number(0));
  final start = code.integer(code.at(inbox, first));
  // The first message if there is none, else after the last.
  final change = code.binary(.mul, code.binary(.sub, start, end), none);
  code.store(.ptr, code.binary(.add, end, change), message);
  code.store(.ptr, inbox, message, last);
}

/// Wakes the isolate of [inbox], which has [state], unless it was woken. A
/// write that a signal interrupts is made again; if it fails otherwise, the
/// next message tries again.
void _wake(Code code, LirValue inbox, LirValue state, SystemCalls system) {
  final isWoken = code.binary(.and, state, code.number(Inbox.isWoken));
  code.when(code.compare(.eq, isWoken, code.number(0)), () {
    final woken = code.binary(.or, state, code.number(Inbox.isWoken));
    code.store(.i64, inbox, woken, Inbox.state);
    final file = code.load(.i64, inbox, Inbox.writing);
    final byte = code.at(inbox, Inbox.state);
    final retry = LirBlock(), failed = LirBlock(), done = LirBlock();
    code.block.end(Jump(LirEdge(retry)));
    code.blocks.addAll([retry, failed]);
    code.block = retry;
    final written = code.add(callSystem('write', [file, byte, code.number(1)]));
    code.block.end(
      Branch(
        code.compare(.lt, written, code.number(0)),
        LirEdge(failed),
        LirEdge(done),
      ),
    );
    code.block = failed;
    final error = code.load(.i32, system.errorAddress(code.block));
    final giveUp = LirBlock();
    code.blocks.add(giveUp);
    code.block.end(
      Branch(
        code.compare(.eq, error, code.number(_interrupted)),
        LirEdge(retry),
        LirEdge(giveUp),
      ),
    );
    code.block = giveUp;
    code.store(.i64, inbox, state, Inbox.state);
    code.block.end(Jump(LirEdge(done)));
    code.blocks.add(done);
    code.block = done;
  });
}

/// The error of the last call of the system, which a signal makes 4.
const _interrupted = 4;

/// The function `.makeNativePort`, which makes the inbox of a native port for
/// a handler that is given up to a number of messages at once, and lets C
/// post to it. Its threads start as messages come. Gives its number, or 0.
LirFunction _makeNativePort() {
  final code = Code([.i64, .i64]);
  final [handler, most] = code.parameters;
  final zero = code.number(0);
  code.returnIf(code.compare(.eq, handler, zero), zero);
  final inbox = code.add(
    callSystem('malloc', [code.number(NativeInbox.bytes)]),
  );
  code.returnIf(code.compare(.eq, code.integer(inbox), zero), zero);
  final none = code.at(zero);
  final lock = code.add(callSystem('pthread_mutex_init', [inbox, none]));
  final condition = code.at(inbox, NativeInbox.condition);
  code.leaveIf(_failed(code, lock), (code) {
    code.add(callSystem('free', [inbox]));
    code.block.end(Return(zero));
  });
  final waits = code.add(callSystem('pthread_cond_init', [condition, none]));
  code.leaveIf(_failed(code, waits), (code) {
    code
      ..add(callSystem('pthread_mutex_destroy', [inbox]))
      ..add(callSystem('free', [inbox]))
      ..block.end(Return(zero));
  });
  final entry = code.add(callSystem('malloc', [code.number(PortEntry.bytes)]));
  code.leaveIf(code.compare(.eq, code.integer(entry), zero), (code) {
    code
      ..add(callSystem('pthread_cond_destroy', [condition]))
      ..add(callSystem('pthread_mutex_destroy', [inbox]))
      ..add(callSystem('free', [inbox]))
      ..block.end(Return(zero));
  });
  for (final place in [
    NativeInbox.first,
    NativeInbox.last,
    NativeInbox.closed,
    NativeInbox.workers,
    NativeInbox.idle,
  ]) {
    code.store(.i64, inbox, zero, place);
  }
  code
    ..store(.i64, inbox, handler, NativeInbox.handler)
    ..store(.i64, inbox, most, NativeInbox.maxWorkers)
    ..store(
      .ptr,
      inbox,
      code.add(SymbolAddress(nativePortWorkerSymbol)),
      NativeInbox.workerFunction,
    );
  final ports = code.add(SymbolAddress(nativePortsSymbol));
  code.add(callSystem('pthread_mutex_lock', [ports]));
  // Numbers of native ports have bit 62 set, which numbers of ports of
  // isolates, at most 62 bits, never have; below it they count the native ports
  // made, so that no number comes again while there are fewer than 2^62.
  final made = code.load(.i64, ports, NativePorts.made);
  final next = code.binary(.add, made, code.number(1));
  code.store(.i64, ports, next, NativePorts.made);
  final number = code.binary(
    .or,
    code.binary(.and, next, code.number((1 << 62) - 1)),
    code.number(1 << 62),
  );
  code.store(.i64, inbox, number, NativeInbox.number);
  final tagged = code.binary(
    .or,
    code.integer(inbox),
    code.number(NativeInbox.tag),
  );
  code
    ..store(
      .ptr,
      entry,
      code.load(.ptr, ports, NativePorts.first),
      PortEntry.next,
    )
    ..store(.i64, entry, number, PortEntry.number)
    ..store(.i64, entry, tagged, PortEntry.inbox)
    ..store(.ptr, ports, entry, NativePorts.first)
    ..add(callSystem('pthread_mutex_unlock', [ports]));
  code.block.end(Return(number));
  return code.function('.makeNativePort', LirSignature([.i64, .i64], .i64));
}

/// Whether [result], of a function of `pthread`, tells of a failure.
LirValue _failed(Code code, LirValue result) => code.compare(
  .ne,
  code.binary(.and, result, code.number(0xffffffff)),
  code.number(0),
);

/// The function `.forgetNativePort`, which lets C no longer post to a native
/// port and tells its thread to end. Gives whether there was such a port.
LirFunction _forgetNativePort() {
  final code = Code([.i64]);
  final number = code.parameters.single, zero = code.number(0);
  final ports = code.add(SymbolAddress(nativePortsSymbol));
  code.add(callSystem('pthread_mutex_lock', [ports]));
  final found = LirBlock([.ptr, .ptr]);
  // Where the entry is linked from, and the entry.
  code.whileNotZero(code.at(ports, NativePorts.first), (link) {
    final entry = code.load(.ptr, link);
    code.leaveIf(code.compare(.eq, code.integer(entry), zero), (code) {
      code.add(callSystem('pthread_mutex_unlock', [ports]));
      code.block.end(Return(zero));
    });
    final inbox = code.load(.i64, entry, PortEntry.inbox);
    final isIt = code.binary(
      .and,
      code.compare(.eq, code.load(.i64, entry, PortEntry.number), number),
      code.binary(.and, inbox, code.number(NativeInbox.tag)),
    );
    code.leaveIf(isIt, (code) {
      code.block.end(Jump(LirEdge(found, [link, entry])));
    });
    return code.at(entry, PortEntry.next);
  });
  code.block.end(Unreachable());
  code.blocks.add(found);
  code.block = found;
  final [link, entry] = found.parameters;
  code.store(.ptr, link, code.load(.ptr, entry, PortEntry.next));
  final inbox = code.at(
    code.binary(
      .sub,
      code.load(.i64, entry, PortEntry.inbox),
      code.number(NativeInbox.tag),
    ),
  );
  code
    ..add(callSystem('free', [entry]))
    ..add(callSystem('pthread_mutex_lock', [inbox]))
    ..store(.i64, inbox, code.number(1), NativeInbox.closed)
    ..add(
      callSystem('pthread_cond_broadcast', [
        code.at(inbox, NativeInbox.condition),
      ]),
    )
    ..add(callSystem('pthread_mutex_unlock', [ports]));
  // Without threads, nothing else frees it.
  final workers = code.load(.i64, inbox, NativeInbox.workers);
  code.leaveIf(code.compare(.eq, workers, zero), (code) {
    freeInbox(code, inbox);
    code.block.end(Return(code.number(1)));
  });
  code.add(callSystem('pthread_mutex_unlock', [inbox]));
  code.block.end(Return(code.number(1)));
  return code.function('.forgetNativePort', LirSignature([.i64], .i64));
}
