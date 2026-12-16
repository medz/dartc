import 'dart:convert';
import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';

part 'src/access.dart';
part 'src/arguments.dart';
part 'src/barrier.dart';
part 'src/capacity.dart';
part 'src/collector.dart';
part 'src/frames.dart';
part 'src/heap.dart';
part 'src/initial.dart';
part 'src/layout.dart';
part 'src/lifetime.dart';
part 'src/pool.dart';
part 'src/spans.dart';
part 'src/threads.dart';
part 'src/transfers.dart';

/// A closed program owns one zero-filled block for its root isolate.
const bindingData = 'dartc.bindings';

/// Library implementation boundaries named by the pinned SDK declarations.
const consoleLine = (library: 'dart:_internal', name: 'printToConsole');
const getConsoleHook = (library: 'dart:_internal', name: 'get:printToZone');
const setConsoleHook = (library: 'dart:_internal', name: 'set:printToZone');

/// Word counts of calls implemented by the runtime at the library boundary.
const libraryServices = {
  parseArgument: 2,
  commandError: 1,
  consoleLine: 1,
  getConsoleHook: 0,
  setConsoleHook: 1,
  readProperty: 2,
  updateProperty: 3,
  detachEvents: 2,
  registerResource: 1,
  accountExternal: 1,
  settleResources: 3,
  nativeAllocate: 1,
  nativeFree: 1,
};
const decimalLine = (library: 'dartc:runtime', name: 'decimalLine');
const decimalText = (library: 'dartc:runtime', name: 'decimalText');
const consoleHookSlot = 'dartc.consoleHook';

/// The slot starts null and only its setter changes it. External services in
/// this command have no callback registration entry outside the closed graph.
Map<Declaration, MirOp> constantServiceResults(Set<Declaration> references) => {
  if (references.contains(getConsoleHook) &&
      !references.contains(setConsoleHook))
    getConsoleHook: NullLiteral(),
};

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
  finish.add(StoreWord(header, finish.add(SubI64(end, start)), .word));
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
    signed = begin.add(SignedLessI64(value, zero));
    magnitude = begin.add(
      SelectI64(signed, begin.add(SubI64(zero, value)), value),
    );
  }
  begin.end = Jump(digits.edge([magnitude, end]));
  final [n, next] = digits.parameters;
  final quotient = narrow
      ? digits.add(
          UnsignedDivideI64(
            digits.add(MulI64(n, begin.number(0xcccccccd))),
            begin.number(1 << 35),
          ),
        )
      : digits.add(UnsignedDivideI64(n, ten));
  final digit = digits.add(SubProductI64(n, quotient, ten));
  final at = digits.offset(next, -1);
  digits.add(StoreWord(at, digits.offset(digit, 48), .byte));
  digits.end = Branch(quotient, digits.edge([quotient, at]), sign.edge([at]));
  if (signed == null) return sign;
  final negative = f.block(), finish = f.block(1);
  final first = sign.parameters.single;
  sign.end = Branch(signed, negative.edge(), finish.edge([first]));
  final minus = negative.offset(first, -1);
  negative.add(StoreWord(minus, negative.number(45), .byte));
  negative.end = Jump(finish.edge([minus]));
  return finish;
}

/// A zero-initialized callback slot. A closed program with no reachable setter
/// can read the initial value directly. The setter and getter share storage.
LirFunction consoleHook(Declaration target, {required bool writable}) {
  final f = WordBuilder(target);
  final writes = target == setConsoleHook;
  final b = f.block(writes ? 1 : 0);
  final zero = b.number(0);
  var result = zero;
  if (writable) {
    final address = b.add(DataAddress(consoleHookSlot));
    if (writes) {
      b.add(StoreWord(address, b.parameters.single, .word));
    } else {
      result = b.add(LoadWord(address, .word));
    }
  }
  b.end = Return(result);
  return f.finish();
}
