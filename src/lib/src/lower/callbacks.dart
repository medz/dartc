import 'package:dartc_compiler/heap.dart' show CallBlock, Callbacks;
import 'package:dartc_compiler/lir.dart';

import 'code.dart';
import 'native_api.dart';
import 'system.dart';
import 'system_calls.dart';

/// The registry holds a process-wide lock, a rotating search position and
/// a pointer to the isolate word and ABI information for each native entry.
const _registry = '.callbackInfo', _cursor = 64, _entries = 72;
const registerCallbackSymbol = '.registerCallback',
    releaseCallbackSymbol = '.releaseCallback';
const _postedSymbol = '.posted', _invokeSymbol = '.invokeCallback';
const _condition = 0, _first = 64, _last = 72, _time = 80;
const _postedBytes = 96;
const postSymbol = '.post', takePostedSymbol = '.takePosted';
const waitPostedSymbol = '.waitPosted';

List<LirData> callbackData(SystemCalls system) => [
  LirData(_registry, [
    for (var i = 0; i < _entries + 8; i++)
      i < 4 ? system.mutexSignature >> (8 * i) & 255 : 0,
  ], writable: true),
  LirData(_postedSymbol, [
    for (var i = 0; i < _postedBytes; i++)
      i < 4 ? system.conditionSignature >> (8 * i) & 255 : 0,
  ], isolated: true),
];

List<LirFunction> callbackFunctions(
  String symbol,
  LirSignature signature,
  SystemCalls system,
) => [
  _register(),
  _release(),
  _enter(),
  _invoke(symbol, signature),
  _post(),
  _take(),
  _wait(system),
];

LirValue _slot(Code code, LirValue index) => code.add(
  PtrAdd(
    code.load(.ptr, code.add(SymbolAddress(_registry)), _entries),
    code.binary(.shl, index, code.number(4)),
  ),
);

/// Reserves a process-wide entry until its isolate closes it or exits.
LirFunction _register() {
  final code = Code([.i64]);
  final table = code.add(SymbolAddress(_registry));
  _lock(code.block);
  code.when(
    code.compare(.eq, code.load(.i64, table, _entries), code.number(0)),
    () {
      final entries = code.add(
        callSystem('calloc', [code.number(Callbacks.count), code.number(16)]),
      );
      code.leaveIf(code.compare(.eq, code.integer(entries), code.number(0)), (
        code,
      ) {
        _lock(code.block, isOver: true);
        code.block.end(Return(code.number(-1)));
      });
      code.store(.ptr, table, entries, _entries);
    },
  );
  final cursor = code.load(.i64, table, _cursor);
  final owner = currentIsolateWord(code.block);
  code.forEach(code.number(Callbacks.count), (i) {
    final slot = code.binary(
      .and,
      code.binary(.add, cursor, i),
      code.number(Callbacks.count - 1),
    );
    final entry = _slot(code, slot);
    code.leaveIf(code.compare(.eq, code.load(.i64, entry), code.number(0)), (
      code,
    ) {
      code.store(.ptr, entry, owner);
      code.store(.i64, entry, code.parameters.single, 8);
      code.store(.i64, table, code.binary(.add, slot, code.number(1)), _cursor);
      _lock(code.block, isOver: true);
      code.block.end(Return(slot));
    });
  });
  _lock(code.block, isOver: true);
  code.block.end(Return(code.number(-1)));
  return code.function(registerCallbackSymbol, LirSignature([.i64], .i64));
}

LirFunction _release() {
  final code = Code([.i64]);
  _lock(code.block);
  code.store(.i64, _slot(code, code.parameters.single), code.number(0));
  _lock(code.block, isOver: true);
  code.block.end(Return());
  return code.function(releaseCallbackSymbol, LirSignature([.i64]));
}

const _message = 'Cannot invoke native callback outside an isolate.\n';

/// Ends the program in [block], from a thread that may not call back.
void _refuse(LirBlock block) {
  final text = block.add(SymbolAddress(callbackMessageSymbol));
  block
    ..add(
      callSystem('write', [
        block.add(ConstInt(2)),
        text,
        block.add(ConstInt(_message.length)),
      ]),
    )
    ..add(callSystem('abort', []))
    ..end(Unreachable());
}

final _invokeSignature = LirSignature([.ptr, .i64, .ptr, .ptr]);
final _postSignature = LirSignature([.ptr, .i64, .i64, .ptr, .ptr]);

/// An ordinary listener only touches its owner's queue while the lock keeps the
/// entry and isolate alive. Synchronous Dart runs after releasing the lock.
LirFunction _enter() {
  final signature = LirSignature([.i64, .ptr, .ptr]);
  final code = Code(signature.parameters);
  final [slot, block, stack] = code.parameters;
  _lock(code.block);
  final entry = _slot(code, slot);
  final owner = code.load(.ptr, entry), info = code.load(.i64, entry, 8);
  final later = code.number(1 << Callbacks.listenerBit);
  final mask = code.number(
    1 << Callbacks.listenerBit | 1 << Callbacks.handlesBit,
  );
  code.leaveIf(
    code.compare(.eq, code.integer(owner), code.number(0)),
    (code) => _refuse(code.block),
  );
  code.leaveIf(code.compare(.eq, code.binary(.and, info, mask), later), (code) {
    code.add(
      Call(postSymbol, _postSignature, [owner, slot, info, block, stack]),
    );
    _lock(code.block, isOver: true);
    code.block.end(Return());
  });
  _lock(code.block, isOver: true);
  final current = currentIsolateWord(code.block);
  code.leaveIf(
    code.compare(.ne, code.integer(current), code.integer(owner)),
    (code) => _refuse(code.block),
  );
  // Negative slots ask Dart to retain handles before queuing the event.
  code.leaveIf(code.binary(.and, info, later), (code) {
    final told = code.binary(.sub, code.number(-1), slot);
    code.add(
      Call(_invokeSymbol, _invokeSignature, [owner, told, block, stack]),
    );
    code.block.end(Return());
  });
  code.add(Call(_invokeSymbol, _invokeSignature, [owner, slot, block, stack]));
  code.block.end(Return());
  return LirFunction(callbackEntrySymbol, signature, code.blocks);
}

/// Enters the isolate before touching its heap or calling Dart.
LirFunction _invoke(String symbol, LirSignature handler) {
  final entry = LirBlock(_invokeSignature.parameters);
  final [_, slot, block, stack] = entry.parameters;
  final done = LirBlock([?handler.result]), failed = LirBlock([.ref, .ref]);
  final call = Call(symbol, handler, [
    slot,
    entry.add(Convert(.ptrToInt, block)),
    entry.add(Convert(.ptrToInt, stack)),
  ]);
  entry.end(Invoke(call, LirEdge(done), LirEdge(failed)));
  done.end(Return());
  failed
    ..add(callSystem('abort', []))
    ..end(Unreachable());
  return LirFunction(
    _invokeSymbol,
    _invokeSignature,
    [entry, done, failed],
    isEntered: true,
    takesIsolate: true,
  );
}

const callbackMessageSymbol = '.callbackMessage';
final callbackMessage = LirData(callbackMessageSymbol, _message.codeUnits);

/// A spawned isolate releases its condition before giving back its storage.
void endCallbackQueue(LirBlock block) {
  block.add(callSystem('pthread_cond_destroy', [_posted(block, _condition)]));
}

LirValue _posted(LirBlock block, int offset) {
  final start = block.add(SymbolAddress(_postedSymbol));
  return block.add(PtrAdd(start, block.add(ConstInt(offset))));
}

void _lock(LirBlock block, {bool isOver = false}) => block.add(
  callSystem(isOver ? 'pthread_mutex_unlock' : 'pthread_mutex_lock', [
    block.add(SymbolAddress(_registry)),
  ]),
);

/// Copies a call to be done later, on any thread.
LirFunction _post() {
  final code = Code(_postSignature.parameters);
  final [_, slot, info, block, stack] = code.parameters;
  final low = code.number((1 << Callbacks.handlesBit) - 1);
  final stackBytes = code.binary(.and, info, low);
  const own = Callbacks.postedBlock + CallBlock.stack;
  final size = code.binary(.add, stackBytes, code.number(own));
  final made = code.add(callSystem('malloc', [size]));
  code.store(.i64, made, code.number(0), Callbacks.postedNext);
  code.store(.i64, made, slot, Callbacks.postedSlot);
  code.add(
    callSystem('memcpy', [
      code.at(made, Callbacks.postedBlock),
      block,
      code.number(CallBlock.stack),
    ]),
  );
  code.add(callSystem('memcpy', [code.at(made, own), stack, stackBytes]));
  final queue = code.add(SymbolAddress(_postedSymbol));
  final last = code.load(.ptr, queue, _last);
  // Append to the tail's next field, or to the head of an empty queue.
  final append = LirBlock([.ptr]);
  code.block.end(
    Branch(
      code.integer(last),
      LirEdge(append, [code.at(last, Callbacks.postedNext)]),
      LirEdge(append, [code.at(queue, _first)]),
    ),
  );
  code.blocks.add(append);
  code.block = append;
  code.store(.ptr, append.parameters.single, made);
  code.store(.ptr, queue, made, _last);
  code.add(callSystem('pthread_cond_signal', [code.at(queue, _condition)]));
  code.block.end(Return());
  return LirFunction(
    postSymbol,
    _postSignature,
    code.blocks,
    isEntered: true,
    takesIsolate: true,
  );
}

/// Takes the first of the calls to be done later, if there are any.
LirFunction _take() {
  final code = Code();
  final queue = code.add(SymbolAddress(_postedSymbol));
  _lock(code.block);
  final first = code.load(.i64, queue, _first);
  code.when(first, () {
    final next = code.load(.i64, first, Callbacks.postedNext);
    code.store(.i64, queue, next, _first);
    code.when(code.compare(.eq, next, code.number(0)), () {
      code.store(.i64, queue, next, _last);
    });
  });
  _lock(code.block, isOver: true);
  code.block.end(Return(first));
  return code.function(takePostedSymbol, LirSignature([], .i64));
}

/// Waits until there is a call to be done later, for some microseconds at most
/// unless that is negative.
LirFunction _wait(SystemCalls system) {
  final entry = LirBlock([.i64]), none = LirBlock(), long = LirBlock();
  final short = LirBlock(), done = LirBlock();
  _lock(entry);
  final first = entry.add(Load(.i64, _posted(entry, _first)));
  entry.end(Branch(first, LirEdge(done), LirEdge(none)));
  final time = entry.parameters.single;
  final isLong = none.add(Compare(.lt, time, none.add(ConstInt(0))));
  none.end(Branch(isLong, LirEdge(long), LirEdge(short)));
  long
    ..add(
      callSystem('pthread_cond_wait', [
        _posted(long, _condition),
        long.add(SymbolAddress(_registry)),
      ]),
    )
    ..end(Jump(LirEdge(done)));
  system.waitFor(
    short,
    _posted(short, _condition),
    short.add(SymbolAddress(_registry)),
    time,
    _posted(short, _time),
  );
  short.end(Jump(LirEdge(done)));
  _lock(done, isOver: true);
  done.end(Return());
  return LirFunction(waitPostedSymbol, LirSignature([.i64]), [
    entry,
    none,
    long,
    short,
    done,
  ]);
}
