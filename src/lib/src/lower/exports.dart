import 'package:dartc_compiler/lir.dart';
import 'package:dartc_driver/dartc_driver.dart'
    show hostDepth, hostEnter, hostLeave;

import 'native_api.dart';
import 'runtime.dart';
import 'system.dart';
import 'system_calls.dart';

const _lockSymbol = '.exportLock';

/// What a library needs to be called.
List<LirData> exportData(SystemCalls system, {required bool sharedDepth}) => [
  // Mixed C entries can read the root depth before entering an isolate.
  LirData(hostDepth, List.filled(8, 0), writable: true, isolated: !sharedDepth),
  LirData(_lockSymbol, system.recursiveMutex, writable: true),
];

/// What handles what calls of exported functions throw.
typedef Uncaught = ({String symbol, LirSignature signature});

/// The functions that do the work of those that a library exports, of which
/// [handlers] tells what each calls, and the names of those.
({List<LirFunction> functions, Map<String, String> names}) exportFunctions(
  Map<String, ({String symbol, LirSignature signature})> handlers, {
  required Uncaught? uncaught,
  required ({String symbol, LirSignature signature})? eventLoop,
  required bool checksStack,
  required SystemCalls system,
  bool startsThread = false,
}) {
  final names = <String, String>{};
  final functions = [
    _enter(system, checksStack: checksStack, startsThread: startsThread),
    _leave(eventLoop, uncaught),
  ];
  for (final MapEntry(key: name, value: handler) in handlers.entries) {
    final symbol = names[name] = '.export.${names.length}';
    functions.add(_export(symbol, handler, uncaught));
  }
  return (functions: functions, names: names);
}

LirFunction _export(
  String symbol,
  ({String symbol, LirSignature signature}) handler,
  Uncaught? uncaught,
) {
  final entry = LirBlock([.ptr, .ptr]);
  final done = LirBlock([?handler.signature.result]);
  entry.add(Call(hostEnter, LirSignature([]), const []));
  final call = Call(handler.symbol, handler.signature, [
    for (final parameter in entry.parameters)
      entry.add(Convert(.ptrToInt, parameter)),
  ]);
  final failed = _guard(entry, call, done, uncaught);
  done
    ..add(Call(hostLeave, LirSignature([]), const []))
    ..end(Return());
  return LirFunction(symbol, LirSignature([.ptr, .ptr]), [
    entry,
    done,
    ...failed,
  ], isEntered: true);
}

/// Lets [block] end with [call], after which [done] follows. What it throws
/// ends the program. Returns the blocks for that.
List<LirBlock> _guard(
  LirBlock block,
  Call call,
  LirBlock done,
  Uncaught? uncaught,
) {
  if (uncaught == null) {
    // Nothing throws.
    final result = block.add(call);
    block.end(Jump(LirEdge(done, [if (call.type != null) result])));
    return const [];
  }
  final failed = LirBlock([.ref, .ref]);
  block.end(Invoke(call, LirEdge(done), LirEdge(failed)));
  failed
    ..add(Call(uncaught.symbol, uncaught.signature, failed.parameters))
    ..add(callSystem('abort', []))
    ..end(Unreachable());
  return [failed];
}

/// Lets one thread use the library until its outermost call returns.
LirFunction _enter(
  SystemCalls system, {
  required bool checksStack,
  required bool startsThread,
}) {
  final entry = LirBlock(), first = LirBlock(), done = LirBlock();
  final mutex = entry.add(SymbolAddress(_lockSymbol));
  entry.add(callSystem('pthread_mutex_lock', [mutex]));
  final place = entry.add(SymbolAddress(hostDepth));
  final depth = entry.add(Load(.i64, place));
  final one = entry.add(ConstInt(1));
  entry
    ..add(Store(.i64, place, entry.add(IntBinary(.add, depth, one))))
    ..end(Branch(depth, LirEdge(done), LirEdge(first)));
  if (checksStack) setStackLimit(first, system);
  if (startsThread) {
    first.add(Call(startThreadSymbol, LirSignature([]), const []));
  }
  first.end(Jump(LirEdge(done)));
  done.end(Return());
  return LirFunction(hostEnter, LirSignature([]), [entry, first, done]);
}

/// Does what was left to be done later, after the last of the calls that are
/// running.
LirFunction _leave(
  ({String symbol, LirSignature signature})? eventLoop,
  Uncaught? uncaught,
) {
  final entry = LirBlock(), blocks = [entry];
  final place = entry.add(SymbolAddress(hostDepth));
  final depth = entry.add(Load(.i64, place));
  final one = entry.add(ConstInt(1));
  var end = entry;
  if (eventLoop != null) {
    // Events may enter the library again on this thread.
    final last = LirBlock(), done = LirBlock([?eventLoop.signature.result]);
    end = LirBlock();
    final isLast = entry.add(Compare(.eq, depth, one));
    entry.end(Branch(isLast, LirEdge(last), LirEdge(end)));
    final call = Call(eventLoop.symbol, eventLoop.signature, const []);
    blocks.addAll([last, done, end, ..._guard(last, call, done, uncaught)]);
    done.end(Jump(LirEdge(end)));
  }
  end.add(Store(.i64, place, end.add(IntBinary(.sub, depth, one))));
  final mutex = end.add(SymbolAddress(_lockSymbol));
  end
    ..add(callSystem('pthread_mutex_unlock', [mutex]))
    ..end(Return());
  return LirFunction(hostLeave, LirSignature([]), blocks);
}
