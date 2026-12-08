import 'package:dartc_compiler/heap.dart' show CallBlock;
import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/native.dart';

import 'builder.dart';
import 'conversions.dart';
import 'native_values.dart';
import 'scope.dart';
import 'types.dart';

/// Makes calls of functions of C.
final class NativeCalls(
  final ProgramScope _scope,
  final FunctionBuilder _builder,
) {
  late final _conversions = Conversions(_scope, _builder);
  late final _values = NativeValues(_scope, _builder);

  HirValue _number(int value) => _builder.add(HirConst(value));

  HirValue _at(HirValue address, int offset) =>
      _builder.add(HirIntBinary(.add, address, _number(offset)));

  HirValue? _call(String name, List<HirValue> arguments) =>
      _builder.call(HirCall(_scope.runtime(name), arguments));

  /// Calls the function at [address], which is of [signature], with values of
  /// [types], giving a result of [resultType].
  HirValue? call(
    HirValue address,
    NativeSignature signature,
    List<HirValue> arguments,
    List<DartType> types,
    DartType resultType,
  ) {
    HirValue? callBlock() =>
        _callBlock(address, signature, arguments, resultType);
    if (!signature.hasHandles) return callBlock();
    // The handles made for the call, also those made for what it is given,
    // are there until it returns, or until what it is given or gives throws,
    // unless the call is thrown out of, which ends it.
    final depth = _call('enterHandles', [_call('handleCount', const [])!])!;
    final value = _builder.cleaningUp(() {
      final value = callBlock();
      _call('leaveHandles', const []);
      return value;
    }, () => _call('leaveHandlesTo', [depth]));
    // An error that C gives is thrown.
    return signature.result is NativeHandle
        ? _call('checkHandle', [value!])
        : value;
  }

  /// Makes what the call is given, fills in its block and makes it, giving its
  /// result.
  HirValue? _callBlock(
    HirValue address,
    NativeSignature signature,
    List<HirValue> arguments,
    DartType resultType,
  ) {
    final passing = passingOf(signature, _scope.natives.types.target);
    final result = passing.result;
    // Nothing is created once the block is being filled in.
    final ready = [
      for (final (i, type) in signature.parameters.indexed)
        _values.prepare(
          arguments[i],
          type,
          isByAddress: passing.parameters[i] is ByAddress,
        ),
    ];
    final resultMemory = result is ByAddress
        ? _values.newMemory(signature.result)
        : null;
    final hasHandles = signature.hasHandles;
    final block = _builder.add(HirMachine(.callBlock, const []));
    void store(int place, HirValue value) =>
        _builder.add(HirMachine(.store64, [_at(block, place), value]));
    for (final (i, type) in signature.parameters.indexed) {
      _values.store(block, passing.parameters[i], type, ready[i]);
    }
    if (result is ByAddress) {
      store(result.place, _values.addressOf(resultMemory!));
    }
    store(CallBlock.target, address);
    store(CallBlock.stackBytes, _number(passing.stackBytes));
    if (hasHandles) {
      _call('callWithHandles', [block]);
    } else {
      _builder.add(HirMachine(.callNative, [block]));
    }
    // What the function was given stays until here.
    for (final value in [...arguments, ...ready, ?resultMemory]) {
      if (value.type != .reference) continue;
      _builder.add(HirMachine(.addressOf, [value]));
    }
    final value = switch (signature.result) {
      NativeVoid() => null,
      _ when resultMemory != null => _values.wrap(resultMemory, resultType),
      final type => _values.load(block, result, type, resultType),
    };
    return value;
  }

  /// Does what a function that is declared as [declared], and calls the one of
  /// C at [address], does with the values that it was given.
  void forward(
    HirValue address,
    NativeSignature signature,
    List<HirValue> arguments,
    FunctionType declared,
  ) {
    final result = call(address, signature, arguments, [
      for (final parameter in declared.formalParameters) parameter.type,
    ], declared.returnType);
    final type = _builder.function.result;
    if (type == null) return _builder.end(HirReturn());
    final value = result ?? _builder.add(HirNull());
    _builder.end(HirReturn(_conversions.coerce(value, type)));
  }
}

/// The parameters of [type] as functions take them.
List<HirType>? parameterTypes(FunctionType type) {
  final found = [for (final p in type.formalParameters) valueType(p.type)];
  return found.contains(null) ? null : found.nonNulls.toList();
}
