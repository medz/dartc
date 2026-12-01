import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';

import 'code.dart';
import 'native_ports.dart';
import 'runtime.dart';
import 'system.dart';
import 'system_calls.dart';

/// The functions of the Dart API that `Dart_InitializeApiDL` looks up, as
/// `dart_api_dl.h` names them, of version 2.7. Those that are deprecated it
/// does itself.
const apiNames = [
  'Dart_PostCObject',
  'Dart_PostInteger',
  'Dart_NewNativePort',
  'Dart_NewConcurrentNativePort',
  'Dart_CloseNativePort',
  'Dart_IsError',
  'Dart_IsApiError',
  'Dart_IsUnhandledExceptionError',
  'Dart_IsCompilationError',
  'Dart_IsFatalError',
  'Dart_GetError',
  'Dart_ErrorHasException',
  'Dart_ErrorGetException',
  'Dart_ErrorGetStackTrace',
  'Dart_NewApiError',
  'Dart_NewCompilationError',
  'Dart_NewUnhandledExceptionError',
  'Dart_PropagateError',
  'Dart_HandleFromPersistent',
  'Dart_HandleFromWeakPersistent',
  'Dart_NewPersistentHandle',
  'Dart_SetPersistentHandle',
  'Dart_DeletePersistentHandle',
  'Dart_NewWeakPersistentHandle',
  'Dart_DeleteWeakPersistentHandle',
  'Dart_NewFinalizableHandle',
  'Dart_DeleteFinalizableHandle',
  'Dart_CurrentIsolate',
  'Dart_ExitIsolate',
  'Dart_EnterIsolate',
  'Dart_GetMainPortId',
  'Dart_Post',
  'Dart_NewSendPort',
  'Dart_NewSendPortEx',
  'Dart_SendPortGetId',
  'Dart_SendPortGetIdEx',
  'Dart_GetCurrentThreadOwnsIsolate',
  'Dart_EnterScope',
  'Dart_ExitScope',
  'Dart_IsNull',
  'Dart_Null',
];

/// Where the functions of [apiNames] are, as a table, and those names, each
/// ending with a 0, with a 0 after the last.
const apiTableSymbol = '.apiTable', apiNamesSymbol = '.apiNames';

/// The key of what each thread has of its own for the isolate that it runs:
/// the address of a word that has where the data of the isolate is. After it
/// is whether it was made.
const _keySymbol = '.isolateKey';

/// Such a word for the first isolate.
const _firstIsolateSymbol = '.firstIsolate';

/// Whether the thread that runs [block] has entered the first isolate.
LirValue runsFirstIsolate(LirBlock block) {
  final key = block.add(Load(.i64, block.add(SymbolAddress(_keySymbol))));
  final word = block.add(callSystem('pthread_getspecific', [key]));
  final first = block.add(SymbolAddress(_firstIsolateSymbol));
  return block.add(
    Compare(
      .eq,
      block.add(Convert(.ptrToInt, word)),
      block.add(Convert(.ptrToInt, first)),
    ),
  );
}

/// Prepares that key, if it was not, and that the thread runs the first
/// isolate.
const startApiSymbol = '.startApi';

const _enterApi = '.enterApi';
final _enterSignature = LirSignature([.ptr, .i64, .ptr]);
final _workSignature = LirSignature([.ptr, .ptr]);

const _message = 'Cannot use the Dart API outside an isolate.\n';
const _messageSymbol = '.apiMessage';
const _keyMessage = 'Cannot make the key for the isolate of each thread.\n';
const _keyMessageSymbol = '.apiKeyMessage';

/// The functions that do the work here rather than in the runtime.
final _own = {
  'Dart_PostCObject': '.postCObjectWork',
  'Dart_PostInteger': '.postIntegerWork',
  'Dart_NewNativePort': '.newNativePortWork',
  'Dart_NewConcurrentNativePort': newConcurrentNativePortWork,
  'Dart_CloseNativePort': '.closeNativePortWork',
  'Dart_CurrentIsolate': '.currentIsolateWork',
  'Dart_ExitIsolate': '.exitIsolateWork',
  'Dart_EnterIsolate': '.enterIsolateWork',
  'Dart_GetCurrentThreadOwnsIsolate': '.ownsIsolateWork',
};

/// The functions of C of the API, by their symbols, and those that do their
/// work.
Map<String, String> apiEntries() => {
  ...nativePortEntries,
  for (final (i, name) in apiNames.indexed) '.$name': _own[name] ?? _work(i),
};

String _work(int number) => '.apiWork.$number';

/// The data for the API.
List<LirData> apiData() => [
  LirData(apiNamesSymbol, [
    for (final name in apiNames) ...[...name.codeUnits, 0],
    0,
  ]),
  LirData(_keySymbol, List.filled(16, 0), writable: true),
  LirData(_firstIsolateSymbol, List.filled(8, 0), writable: true),
  LirData(_messageSymbol, _message.codeUnits),
  LirData(_keyMessageSymbol, _keyMessage.codeUnits),
];

LirTable apiTable() =>
    LirTable(apiTableSymbol, [for (final name in apiNames) '.$name']);

/// The functions for the API, of which [api], of [signature], is done by the
/// runtime. [hasIsolated] tells whether there is data of the first isolate.
/// If [stackOf] is given, isolates check their stack, which a thread that
/// enters one makes its own through it.
List<LirFunction> apiFunctions(
  String api,
  LirSignature signature, {
  required bool hasIsolated,
  SystemCalls? stackOf,
}) => [
  for (final (i, name) in apiNames.indexed)
    if (!_own.containsKey(name)) _runtimeWork(i),
  _enter(api, signature),
  if (stackOf != null) _takeStack(stackOf),
  _isolateWork('.currentIsolateWork', (code, key, words) {
    final word = code.add(callSystem('pthread_getspecific', [key]));
    return code.integer(word);
  }),
  _isolateWork('.exitIsolateWork', (code, key, words) {
    final none = code.add(Convert(.intToPtr, code.number(0)));
    code.add(callSystem('pthread_setspecific', [key, none]));
    return null;
  }),
  _isolateWork('.enterIsolateWork', (code, key, words) {
    final word = code.at(words[0]);
    code.add(callSystem('pthread_setspecific', [key, word]));
    if (stackOf != null) {
      code.add(Call(_takeStackSymbol, LirSignature([.ptr]), [word]));
    }
    return null;
  }),
  // No thread owns an isolate as the official runtime has it.
  _isolateWork('.ownsIsolateWork', (code, key, words) => code.number(0)),
  _start(hasIsolated: hasIsolated),
];

const _takeStackSymbol = '.takeStack';

/// Lets the isolate of a word check the stack of the thread that calls it,
/// which enters it.
LirFunction _takeStack(SystemCalls system) {
  final block = LirBlock([.ptr]);
  setStackLimit(block, system);
  block.end(Return());
  return LirFunction(
    _takeStackSymbol,
    LirSignature([.ptr]),
    [block],
    isEntered: true,
    takesIsolate: true,
  );
}

/// Writes [message], which is at [symbol], and ends the program.
void _abort(Code code, String symbol, String message) {
  code
    ..add(
      callSystem('write', [
        code.number(2),
        code.add(SymbolAddress(symbol)),
        code.number(message.length),
      ]),
    )
    ..add(callSystem('abort', []))
    ..block.end(Unreachable());
}

LirValue _key(Code code) =>
    code.load(.i64, code.add(SymbolAddress(_keySymbol)));

/// A function of the API that [work] does, given the key and the arguments,
/// giving the result, if there is one.
LirFunction _isolateWork(
  String symbol,
  LirValue? Function(Code code, LirValue key, List<LirValue> words) work,
) {
  final code = Code(_workSignature.parameters);
  final block = code.parameters.first;
  final words = [code.load(.i64, block, CallBlock.words)];
  final result = work(code, _key(code), words);
  if (result != null) code.store(.i64, block, result, CallBlock.resultWords);
  code.block.end(Return());
  return code.function(symbol, _workSignature);
}

/// The function of the API with [number], which the runtime does for the
/// isolate that the thread runs.
LirFunction _runtimeWork(int number) {
  final code = Code(_workSignature.parameters);
  final block = code.parameters.first;
  final word = code.add(callSystem('pthread_getspecific', [_key(code)]));
  final none = code.compare(.eq, code.integer(word), code.number(0));
  code.leaveIf(none, (code) => _abort(code, _messageSymbol, _message));
  code
    ..add(Call(_enterApi, _enterSignature, [word, code.number(number), block]))
    ..block.end(Return());
  return code.function(_work(number), _workSignature);
}

/// Has the isolate of a word do the work of the function of the API with a
/// number, given the block of the call.
LirFunction _enter(String api, LirSignature signature) {
  final entry = LirBlock(_enterSignature.parameters);
  final [_, number, block] = entry.parameters;
  final done = LirBlock([?signature.result]), failed = LirBlock([.ref, .ref]);
  final call = Call(api, signature, [
    number,
    entry.add(Convert(.ptrToInt, block)),
  ]);
  entry.end(Invoke(call, LirEdge(done), LirEdge(failed)));
  done.end(Return());
  // It catches everything itself.
  failed
    ..add(callSystem('abort', []))
    ..end(Unreachable());
  return LirFunction(
    _enterApi,
    _enterSignature,
    [entry, done, failed],
    isEntered: true,
    takesIsolate: true,
  );
}

/// The function at [startApiSymbol].
LirFunction _start({required bool hasIsolated}) {
  final code = Code();
  final key = code.add(SymbolAddress(_keySymbol));
  final made = code.load(.i64, key, 8);
  code.when(code.compare(.eq, made, code.number(0)), () {
    final none = code.add(Convert(.intToPtr, code.number(0)));
    final failed = code.add(callSystem('pthread_key_create', [key, none]));
    final low = code.binary(.and, failed, code.number(0xffffffff));
    code.leaveIf(code.compare(.ne, low, code.number(0)), (code) {
      _abort(code, _keyMessageSymbol, _keyMessage);
    });
    code.store(.i64, key, code.number(1), 8);
  });
  storeHandleFinalizer(code);
  final first = code.add(SymbolAddress(_firstIsolateSymbol));
  if (hasIsolated) {
    code.store(.ptr, first, code.add(SymbolAddress(isolateSymbol)));
  }
  code
    ..add(callSystem('pthread_setspecific', [_key(code), first]))
    ..block.end(Return());
  return code.function(startApiSymbol, LirSignature([]));
}

/// Says that the thread runs the isolate that [word] has, or none if that is
/// null.
void setIsolate(LirBlock block, LirValue? word) {
  final key = block.add(Load(.i64, block.add(SymbolAddress(_keySymbol))));
  final value = word ?? block.add(Convert(.intToPtr, block.add(ConstInt(0))));
  block.add(callSystem('pthread_setspecific', [key, value]));
}
