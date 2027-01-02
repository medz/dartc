/// The functions in LIR that programs share: the heap with its collector,
/// threads, isolates, throwing and services of the systems.
library;

import 'dart:convert';
import 'dart:math' show max, min;
import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';

import 'src/heap_words.dart';
import 'src/isolate_words.dart';
import 'src/pool_words.dart';

export 'src/heap_words.dart' show hashedPlace;
export 'src/isolate_words.dart'
    show
        isolateCaught,
        isolateMailbox,
        isolateStackBase,
        libraryHosts,
        signalStackBytes,
        stackGuardBytes,
        templateStart,
        workersLeaving;

part 'src/access.dart';
part 'src/arena.dart';
part 'src/barrier.dart';
part 'src/capacity.dart';
part 'src/callbacks.dart';
part 'src/collector.dart';
part 'src/diagnostics.dart';
part 'src/features.dart';
part 'src/frames.dart';
part 'src/growth.dart';
part 'src/heap.dart';
part 'src/initial.dart';
part 'src/isolate_layout.dart';
part 'src/isolates.dart';
part 'src/library_isolates.dart';
part 'src/layout.dart';
part 'src/lifetime.dart';
part 'src/new_arrays.dart';
part 'src/nursery.dart';
part 'src/overflow.dart';
part 'src/peaks.dart';
part 'src/pool.dart';
part 'src/process_end.dart';
part 'src/program_threads.dart';
part 'src/settling.dart';
part 'src/sharing.dart';
part 'src/spans.dart';
part 'src/stress.dart';
part 'src/strings.dart';
part 'src/system.dart';
part 'src/threads.dart';
part 'src/tracer.dart';
part 'src/transfers.dart';
part 'src/unwinding.dart';

/// A closed program owns one zero-filled block for its root isolate.
const bindingData = 'dartc.bindings';

/// Word counts of the calls that the collector and the allocator answer.
final heapServices = {
  allocateObject: 2,
  allocateUnset: 2,
  allocateBytes: 2,
  allocateReferences: 2,
  allocateBuffer: 2,
  allocateUnsetBuffer: 2,
  hashAddress: 1,
  holdObjects: 1,
  rememberStore: 1,
  rememberElement: 2,
  growStorage: 6,
  releaseStorage: 1,
  lookupFrame: 2,
  inArena: 1,
  wordOfReference: 1,
  referenceOfWord: 1,
  sizeOfInstance: 1,
  layoutTable: 0,
  registerResource: 1,
  accountExternal: 1,
  _nextAttachment: 0,
  runningFinalizer: 0,
  countCollections: 0,
  closeResourcesAtExit: 0,
  disposeHeap: 0,
  dropHeap: 0,
};

/// Word counts of calls implemented by the runtime at the library boundary.
final libraryServices = {
  ...heapServices,
  ...threadFunctions,
  copyString: 3,
  joinStrings: 2,
  commandError: 1,
  consoleLine: 1,
  monotonicTime: 0,
  wallTime: 0,
  startIsolate: 3,
  endIsolate: 0,
  enterKernel: 7,
  startSteps: 1,
  signalReturn: 0,
  nativeAllocate: 1,
  nativeFree: 1,
  makeThreadKey: 2,
  setThreadValue: 2,
  returnFromC: 0,
  enterC: 0,
  openLibrary: 2,
  findSymbol: 2,
  closeLibrary: 1,
  claimCallbacks: 0,
  checkCallbackThread: 0,
  compareExchange: 3,
  cipherInstructions: 0,
  trampolines: 0,
  currentIsolate: 0,
  sharedWord: 0,
  waitPlaces: 0,
  featureSpace: 0,
  featureTable: 0,
  featureLock: 0,
  programId: 0,
};
const decimalLine = Declaration(library: 'dartc:runtime', name: 'decimalLine');
const decimalText = Declaration(library: 'dartc:runtime', name: 'decimalText');

/// An unsigned byte length followed by UTF-8. The supported string operations
/// borrow this view for the duration of a call, including embedded zero bytes.
Uint8List textConstant(String value) {
  final bytes = utf8.encode(value);
  final data = ByteData(8 + bytes.length)..setUint64(0, bytes.length, .little);
  return data.buffer.asUint8List()..setAll(8, bytes);
}

/// Fits the length word, sign and all decimal digits of any signed int64.
const maxDecimalBytes = 20;
const decimalBufferBytes = 8 + maxDecimalBytes;

/// Formats into caller storage. Unsigned magnitude includes the minimum int.
/// Digits grow backwards so the loop needs no reversal or size prepass.
LirFunction formatDecimal() {
  final f = WordBuilder(decimalText);
  final begin = f.block(2);
  final [value, buffer] = begin.parameters;
  final end = begin.offset(buffer, decimalBufferBytes);
  final finish = decimalDigits(f, begin, value, end);
  final start = finish.parameters.single;
  final header = finish.offset(start, -8);
  finish.write(header, 0, finish.minus(end, start));
  finish.end = Return(header);
  return f.finish();
}

/// Place the decimal representation immediately before [end]. The
/// continuation takes the address of its first byte as its only input.
WordBlock decimalDigits(
  WordBuilder f,
  WordBlock begin,
  ValueId value,
  ValueId end, {
  bool narrow = false,
}) {
  final digits = f.block(2), sign = f.block(1);
  final ten = begin.number(10);
  ValueId? signed;
  var magnitude = value;
  if (!narrow) {
    final zero = begin.number(0);
    signed = begin.less(value, zero);
    magnitude = begin.choose(signed, begin.minus(zero, value), value);
  }
  begin.jump(digits, [magnitude, end]);
  final [n, next] = digits.parameters;
  final quotient = narrow
      ? digits.divided(
          digits.times(n, begin.number(0xcccccccd)),
          begin.number(1 << 35),
        )
      : digits.divided(n, ten);
  final digit = digits.minusProduct(n, quotient, ten);
  final at = digits.offset(next, -1);
  digits.store(at, digits.offset(digit, 48), .byte);
  digits.fork(quotient, digits.edge([quotient, at]), sign.edge([at]));
  if (signed == null) return sign;
  final negative = f.block(), finish = f.block(1);
  final first = sign.parameters.single;
  sign.fork(signed, negative.edge(), finish.edge([first]));
  final minus = negative.offset(first, -1);
  negative.store(minus, negative.number(45), .byte);
  negative.jump(finish, [minus]);
  return finish;
}
