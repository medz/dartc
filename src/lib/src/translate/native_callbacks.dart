import 'package:analyzer/dart/element/type.dart';
import 'package:dartc_compiler/hir.dart';
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';

import 'builder.dart';
import 'closure.dart';
import 'conversions.dart';
import 'native_values.dart';
import 'scope.dart';
import 'types.dart';

/// What a function of C that a program makes does.
typedef NativeCallback = ({
  /// The function that it calls.
  HirValue function,

  /// What it gives if that throws, if it gives anything. A function that is
  /// called later lets that happen.
  HirValue? exceptional,
  bool isLater,
});

/// Makes functions of C that call functions of programs.
final class NativeCallbackTable(
  final ProgramScope _scope,
  final SourceUnit _unit,
) {
  /// A function of the runtime that does what [callback] does for functions of
  /// C of [signature], which is of [type] in Dart.
  HirValue create(
    FunctionBuilder builder,
    NativeSignature signature,
    FunctionType type,
    NativeCallback callback,
  ) {
    final (:function, :exceptional, :isLater) = callback;
    final target = HirField('function', .reference);
    final other = HirField('exceptional', .reference);
    final class_ = HirClass('callback ${describeType(type)}', null, [
      target,
      other,
    ]);
    final own = _callbackBody(class_);
    final self = own.inputs.first;
    _define(
      own,
      signature,
      type,
      own.add(HirLoad(target, self)),
      exceptional == null || isLater
          ? null
          : () => own.add(HirLoad(other, self)),
      isLater: isLater,
    );
    final object = builder.create(class_);
    builder
      ..add(HirStore(target, object, function))
      ..add(
        HirStore(
          other,
          object,
          exceptional == null
              ? builder.add(HirNull())
              : Conversions(_scope, builder).coerce(exceptional, .reference),
        ),
      );
    return object;
  }

  void _define(
    FunctionBuilder builder,
    NativeSignature signature,
    FunctionType type,
    HirValue function,
    HirValue Function()? exceptional, {
    required bool isLater,
  }) {
    final passing = passingOf(signature, _scope.natives.types.target);
    final values = NativeValues(_scope, builder);
    final conversions = Conversions(_scope, builder);
    final [_, block, stack] = builder.inputs;
    final result = signature.result;
    void finish(HirValue? value) {
      if (value != null && result is! NativeVoid && !isLater) {
        values.storeResult(block, passing.result, result, value);
      }
      builder.end(HirReturn(builder.add(HirNull())));
    }

    void work() {
      final arguments = [
        for (final (i, native) in signature.parameters.indexed)
          conversions.coerce(
            values.load(
              block,
              passing.parameters[i],
              native,
              type.formalParameters[i].type,
              stack: stack,
            ),
            .reference,
          ),
      ];
      // The handles that were kept for a call that is done later are given
      // up once their objects are taken.
      if (isLater) _handles(builder, signature, passing, keeps: false);
      final selector = _scope.callSelector(0, arguments.length, const []);
      final given = builder.call(
        HirVirtualCall(selector, function, arguments),
      )!;
      finish(
        result is NativeVoid
            ? null
            : conversions.coerce(given, valueType(type.returnType)!),
      );
    }

    if (isLater) {
      work();
    } else {
      final caught = builder.handler();
      builder
        ..within(caught, work)
        ..enter(caught);
      // C is given what was thrown as an error, as the official runtime does.
      // That error is an object whatever the function gives.
      if (result is NativeHandle && exceptional == null) {
        final error = builder.call(
          HirCall(_scope.runtime('unhandledError'), builder.resultsOf(caught)),
        )!;
        values.storeResult(block, passing.result, result, error);
        builder.end(HirReturn(builder.add(HirNull())));
        builder.finish();
        return;
      }
      final value = exceptional?.call();
      finish(
        value == null
            ? null
            : conversions.coerce(value, valueType(type.returnType)!),
      );
    }
    builder.finish();
  }

  /// A function of the runtime that keeps the handles that a call of a
  /// function of C of [signature], which is done later, takes, in place of
  /// the handles themselves, given the block of the call and its stack; or,
  /// unless it [keeps], gives those kept handles up.
  HirValue keeper(
    FunctionBuilder builder,
    NativeSignature signature, {
    required bool keeps,
  }) {
    final class_ = HirClass(
      keeps ? 'handle keeper' : 'handle forgetter',
      null,
      const [],
    );
    final own = _callbackBody(class_);
    _handles(
      own,
      signature,
      passingOf(signature, _scope.natives.types.target),
      keeps: keeps,
    );
    own
      ..end(HirReturn(own.add(HirNull())))
      ..finish();
    return builder.create(class_);
  }

  /// Registers a callback with the runtime's (self, block, stack) signature.
  FunctionBuilder _callbackBody(HirClass class_) {
    final body = HirFunction(class_.name, const [
      .reference,
      .integer,
      .integer,
    ], .reference);
    final declared = _scope.runtimeFunctionType('Callback');
    _scope
      ..addLocalFunction(body)
      ..addClosure(
        Closure(
          class_,
          declared.formalParameters,
          () => body,
          (_, self) => [self],
          typeValue: (builder) => _scope.typeValue(builder, declared)!,
        ),
      );
    return FunctionBuilder(_unit, body, const []);
  }

  /// Replaces the handles in a callback's arguments with persistent ones, or
  /// releases those handles after the arguments have been read.
  void _handles(
    FunctionBuilder own,
    NativeSignature signature,
    CallPassing passing, {
    required bool keeps,
  }) {
    final [_, block, stack] = own.inputs;
    final values = NativeValues(_scope, own);
    for (final (i, type) in signature.parameters.indexed) {
      if (type is! NativeHandle) continue;
      final place = switch (passing.parameters[i]) {
        InPieces(:final pieces) => pieces.single.place,
        ByAddress(:final place) => place,
      };
      final word = values.placeIn(block, place, stack: stack);
      final handle = own.add(HirMachine(.load64, [word]));
      if (keeps) {
        final kept = own.call(HirCall(_scope.runtime('keepHandle'), [handle]))!;
        own.add(HirMachine(.store64, [word, kept]));
      } else {
        own.call(HirCall(_scope.runtime('forgetHandle'), [handle]));
      }
    }
  }
}
