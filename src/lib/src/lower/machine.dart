import 'package:dartc_compiler/heap.dart' show CallBlock, outputBufferBytes;
import 'package:dartc_compiler/native.dart' show ManagedHeap;
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/lir.dart';

import 'callbacks.dart';
import 'isolates.dart';
import 'lookup.dart';
import 'native_api.dart';
import 'native_ports.dart';
import 'output.dart';
import 'system.dart';
import 'system_calls.dart';

/// The isolated word read by polls and written by admitted senders.
const immediateKillSymbol = '.immediateKill';

/// Lowers the operations of the runtime.
final class MachineLowering(
  final SystemCalls _calls, {
  required final bool collectsAlways,
  required final bool hasNativeMessageEntry,
  required final bool pollsImmediateKill,
}) {
  /// Whether the program writes to files.
  bool writesOutput = false;

  bool resolvesHosts = false;

  /// Whether it uses what the process has at [processSymbol].
  bool usesProcess = false;

  /// Whether it uses the word at [nativeFrameSymbol].
  bool get keepsNativeFrame =>
      _calls.output.isolate.offsets.containsKey(nativeFrameSymbol);

  /// Whether it calls functions of C, and which ones it names.
  bool get callsNative =>
      _calls.output.isolate.offsets.containsKey(callBlockSymbol);
  final nativeFunctions = <String>{};
  final dartFunctions = <String, HirLeafFunction>{};

  /// The address of the function of C called [name].
  LirValue nativeFunction(LirBlock block, String name) {
    nativeFunctions.add(name);
    return block.add(Convert(.ptrToInt, block.add(SymbolAddress(name))));
  }

  /// Whether the program uses the registry shared by isolates.
  bool usesPortRegistry = false;

  /// Whether the program can give C any native port entries.
  bool usesNativePorts = false;

  /// Whether C can call the functions of the Dart API.
  bool usesApi = false;

  /// What some give the addresses of.
  static const _symbols = <HirMachineOp, String>{
    .handlers: handlerSymbol,
    .codeStart: textSymbol,
    .sourcePlaces: placesSymbol,
    .buildIdentity: buildIdSymbol,
    .nativeFrame: nativeFrameSymbol,
    .callbacks: callbacksSymbol,
    .nativePorts: nativePortsSymbol,
    .postCObject: postCObjectSymbol,
    .postInteger: postIntegerSymbol,
    .newNativePort: newNativePortSymbol,
    .closeNativePort: closeNativePortSymbol,
    .apiTable: apiTableSymbol,
    .apiNames: apiNamesSymbol,
  };

  /// Remembers what [op] needs.
  void _note(HirMachineOp op) {
    if (op == .nativeFrame || op == .callNative) {
      _calls.output.reserve(nativeFrameSymbol, 8);
    }
    if (op == .callBlock || op == .callNative) {
      _calls.output.reserve(callBlockSymbol, CallBlock.size);
    }
    if (op.providesNativeApi) usesApi = true;
    if (op.providesNativeMessageEntry ||
        op == .newNativePort ||
        op == .closeNativePort) {
      usesNativePorts = true;
    }
    if (op == .nativePorts) usesPortRegistry = true;
  }

  /// How some read and write memory.
  static const _loads = <HirMachineOp, Width>{
    .load8: .u8,
    .load16: .u16,
    .load32: .u32,
    .load32Signed: .i32,
    .load64: .i64,
    .loadSingle: .f32,
    .loadDouble: .f64,
  };
  static const _stores = <HirMachineOp, Width>{
    .store8: .u8,
    .store16: .u16,
    .store32: .u32,
    .store64: .i64,
    .storeSingle: .f32,
    .storeDouble: .f64,
  };

  /// The functions of the C library that do the work of some.
  static const _functions = <HirMachineOp, String>{
    .sine: 'sin',
    .cosine: 'cos',
    .tangent: 'tan',
    .arcSine: 'asin',
    .arcCosine: 'acos',
    .arcTangent: 'atan',
    .exponential: 'exp',
    .logarithm: 'log',
    .arcTangent2: 'atan2',
    .power: 'pow',
  };

  /// Adds [op] to [block], returning its result if it has one.
  LirValue? lower(LirBlock block, HirMachineOp op, List<LirValue> arguments) {
    LirValue number(int value) => block.add(ConstInt(value));
    LirValue address() => block.add(Convert(.intToPtr, arguments[0]));
    LirValue load(Width width) => block.add(Load(width, address()));
    LirValue symbol(String name) =>
        block.add(Convert(.ptrToInt, block.add(SymbolAddress(name))));
    _note(op);
    if (op.service case final service?) {
      return block.add(callSystem(service.symbol, arguments));
    }
    if (_symbols[op] case final name?) return symbol(name);
    if (_functions[op] case final name?) {
      return block.add(callSystem(name, arguments));
    }
    if (_loads[op] case final width?) return load(width);
    if (_stores[op] case final width?) {
      block.add(Store(width, address(), arguments[1]));
      return null;
    }
    switch (op) {
      case .newIsolate:
        return block.add(Call(newIsolateSymbol, LirSignature([], .i64), []));
      case .lookupEntry:
        resolvesHosts = true;
        return symbol(lookupEntrySymbol);
      case .isolateEntry:
        return symbol(isolateEntrySymbol);
      case .registerCallback ||
          .releaseCallback ||
          .takePosted ||
          .waitPosted ||
          .callBlock ||
          .callNative:
        return _callC(block, op, arguments);
      case .mapMemory:
        return _map(block, arguments.single);
      case .unmapMemory:
        block.add(callSystem('munmap', arguments));
        return null;
      case .zeroMemory:
        block.add(callSystem('bzero', arguments));
        return null;
      case .outputBuffer:
        _calls.output.reserve(bufferSymbol, outputBufferBytes);
        return symbol(bufferSymbol);
      case .write:
        writesOutput = true;
        final [file, from, count] = arguments;
        final start = block.add(Convert(.intToPtr, from));
        block.add(Call(writeSymbol, writeSignature, [file, start, count]));
        return null;
      case .formatDouble:
        final [value, digits, to] = arguments;
        final start = block.add(Convert(.intToPtr, to));
        _calls.formatDouble(block, value, digits, start, outputBufferBytes);
        return null;
      case .parseDouble:
        final none = block.add(Convert(.intToPtr, number(0)));
        return block.add(callSystem('strtod', [address(), none]));
      case .processData:
        usesProcess = true;
        return symbol(processSymbol);
      case .realTime || .steadyTime || .localTime || .randomBits || .pause:
        return _system(block, op, arguments);
      case .classNumber:
        return block.add(
          Load(.u32, arguments.single, offset: ManagedHeap.format.tag),
        );
      case .addressOf:
        return block.add(Convert(.refToInt, arguments.single));
      case .objectAt:
        return block.add(Convert(.intToRef, arguments.single));
      case .resume:
        final [frame, code, exception, trace] = arguments;
        block.add(Resume(frame, code, exception, trace));
        return null;
      case .divide:
        return block.add(IntBinary(.div, arguments[0], arguments[1]));
      case .trailingZeros:
        return block.add(TrailingZeros(arguments.single));
      case .isSame:
        return block.add(Compare(.eq, arguments[0], arguments[1]));
      case .trap:
        // Code never continues after it.
        return null;
      case .frameAddress:
        return block.add(FrameAddress());
      case .inlineStart:
        return number(ManagedHeap.format.payload);
      case .canReceiveNativeMessages:
        return number(hasNativeMessageEntry ? 1 : 0);
      case .pollsImmediateKill:
        return number(pollsImmediateKill ? 1 : 0);
      case .immediateKillAddress:
        return pollsImmediateKill ? symbol(immediateKillSymbol) : number(0);
      case .immediateKillPending:
        if (!pollsImmediateKill) return number(0);
        return block.add(
          Load(.i64, block.add(SymbolAddress(immediateKillSymbol))),
        );
      default:
        throw StateError('No code for ${op.name}.');
    }
  }

  /// Calls functions of C, or handles calls from there.
  LirValue? _callC(LirBlock block, HirMachineOp op, List<LirValue> arguments) {
    switch (op) {
      case .registerCallback:
        return block.add(
          Call(registerCallbackSymbol, LirSignature([.i64], .i64), arguments),
        );
      case .releaseCallback:
        block.add(Call(releaseCallbackSymbol, LirSignature([.i64]), arguments));
        return null;
      case .takePosted:
        return block.add(Call(takePostedSymbol, LirSignature([], .i64), []));
      case .waitPosted:
        block.add(Call(waitPostedSymbol, LirSignature([.i64]), arguments));
        return null;
      case .callBlock:
        return block.add(
          Convert(.ptrToInt, block.add(SymbolAddress(callBlockSymbol))),
        );
      default:
        final address = block.add(Convert(.intToPtr, arguments.single));
        block.add(Call(callNativeSymbol, callNativeSignature, [address]));
        return null;
    }
  }

  /// Asks the system for times and random bits.
  LirValue? _system(LirBlock block, HirMachineOp op, List<LirValue> arguments) {
    LirValue number(int value) => block.add(ConstInt(value));
    switch (op) {
      case .realTime:
        return _calls.realTime(block);
      case .steadyTime:
        return _calls.steadyTime(block);
      case .localTime:
        final from = block.add(Convert(.intToPtr, arguments.single));
        final to = block.add(PtrAdd(from, number(8)));
        block.add(callSystem('localtime_r', [from, to]));
        return null;
      case .pause:
        block.add(callSystem('usleep', arguments));
        return null;
      default:
        final bits = _calls.randomBits(block);
        return block.add(IntBinary(.and, bits, number(0xffffffff)));
    }
  }

  /// Private, anonymous memory that can be read and written, or 0.
  LirValue _map(LirBlock block, LirValue bytes) {
    const readWrite = 3, failed = -1;
    LirValue number(int value) => block.add(ConstInt(value));
    final found = block.add(
      callSystem('mmap', [
        number(0),
        bytes,
        number(readWrite),
        number(_calls.anonymousMemory),
        number(-1),
        number(0),
      ]),
    );
    final hasFailed = block.add(Compare(.eq, found, number(failed)));
    // All bits where it succeeded, none where it failed.
    final mask = block.add(IntBinary(.sub, hasFailed, number(1)));
    return block.add(IntBinary(.and, found, mask));
  }
}
