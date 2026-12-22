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
part 'src/callbacks.dart';
part 'src/circular.dart';
part 'src/collector.dart';
part 'src/exponent.dart';
part 'src/floating.dart';
part 'src/frames.dart';
part 'src/heap.dart';
part 'src/initial.dart';
part 'src/inverse.dart';
part 'src/layout.dart';
part 'src/lifetime.dart';
part 'src/linux.dart';
part 'src/linux_workers.dart';
part 'src/numbers.dart';
part 'src/overflow.dart';
part 'src/pool.dart';
part 'src/remainder.dart';
part 'src/spans.dart';
part 'src/strings.dart';
part 'src/threads.dart';
part 'src/transfers.dart';
part 'src/unwinding.dart';

/// A closed program owns one zero-filled block for its root isolate.
const bindingData = 'dartc.bindings';

/// The numeric services have no native imports or mutable storage.
final numericServices = {
  _trig: (arity: 2, build: _circularService),
  for (final fn in NumericFunction.values)
    fn.declaration: (arity: fn.arity, build: () => _numberFunction(fn)),
};

final numericTables = {
  for (final t in [
    _steps,
    _tangents,
    _octants,
    _directions,
    _reflections,
    _arcCoefficients,
    _atanCoefficients,
    _logTable,
    _expStep,
  ])
    t.symbol: t.bytes,
  _quadrants: _quadrantTable,
  _reciprocal: _reciprocalTable,
  _expGrid: _expGridTable,
};

LirFunction _numberFunction(NumericFunction fn) => switch (fn) {
  .remainder => _remainder(),
  .modulo => _modulo(),
  .integerPower => _integerPower(),
  .sine => _trigonometric(fn, _trig, 0),
  .cosine => _trigonometric(fn, _trig, 1),
  .tangent => _trigonometric(fn, _trig, _stepBytes),
  .arcSine => _Numbers(fn.declaration, fn.signature)._reducedArc(cosine: false),
  .arcCosine => _Numbers(
    fn.declaration,
    fn.signature,
  )._reducedArc(cosine: true),
  .arcTangent => _Numbers(fn.declaration, fn.signature)._tangentArc(),
  .arcTangent2 => _Numbers(fn.declaration, fn.signature)._fullArc(),
  .power || .exponential || .logarithm => _Exponent(fn).build(),
};

/// Word counts of calls implemented by the runtime at the library boundary.
const libraryServices = {
  stringEquals: 2,
  integerString: 1,
  floatingString: 1,
  copyString: 3,
  sliceString: 3,
  stringUtf8: 1,

  parseArgument: 2,
  commandError: 1,
  consoleLine: 1,
  errorNumber: 1,
  monotonicTime: 0,
  readProperty: 2,
  updateProperty: 3,
  detachEvents: 2,
  registerResource: 1,
  accountExternal: 1,
  settleResources: 3,
  nativeAllocate: 1,
  nativeFree: 1,
  openLibrary: 2,
  findSymbol: 2,
  closeLibrary: 1,
  openCallback: 2,
  closeCallback: 1,
  closeListener: 1,
  callbackKeepsAlive: 1,
  keepCallbackAlive: 2,
  callbackContext: 1,
  callbackStorage: 0,
  checkCallbackThread: 0,
  postCallback: 2,
};
const decimalLine = (library: 'dartc:runtime', name: 'decimalLine');
const decimalText = (library: 'dartc:runtime', name: 'decimalText');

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
