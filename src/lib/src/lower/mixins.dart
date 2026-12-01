import 'dart:collection';
import 'dart:typed_data';

import 'package:dartc_compiler/hir.dart';

import 'dispatch.dart';

/// The mixin applications that another application's body can implement.
Map<HirFunction, HirFunction> sharedMixinBodies(
  HirModule module,
  ObjectLayout layout,
) {
  final members = <Object, List<HirFunction>>{};
  for (final function in module.functions) {
    if (function.mixinMember case final member?) {
      (members[member] ??= []).add(function);
    }
  }
  var groups = members.values.where((group) => group.length > 1).toList();
  final bodies = {
    for (final group in groups)
      for (final function in group) function: _body(function, layout),
  };
  // A split can distinguish the callers of this member, including recursion.
  // Each such round increases the number of groups in this finite set.
  while (true) {
    final shared = {
      for (final group in groups)
        for (final other in group.skip(1)) other: group.first,
    };
    Object? target(Object? item) =>
        item is HirFunction ? shared[item] ?? item : item;
    final next = <List<HirFunction>>[];
    for (final group in groups) {
      if (group.length == 1) {
        next.add(group);
        continue;
      }
      final parts = LinkedHashMap<List<Object?>, List<HirFunction>>(
        equals: (a, b) => _same(a, b, target),
        hashCode: (body) => Object.hashAll(body.map(target)),
      );
      for (final function in group) {
        parts.putIfAbsent(bodies[function]!, () => []).add(function);
      }
      next.addAll(parts.values);
    }
    if (groups.length == next.length) return shared;
    groups = next;
  }
}

bool _same(List<Object?> a, List<Object?> b, Object? Function(Object?) target) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (target(a[i]) != target(b[i])) return false;
  }
  return true;
}

/// The ordered operations and edges, with values and blocks numbered locally.
List<Object?> _body(HirFunction function, ObjectLayout layout) {
  final blocks = {for (final (i, b) in function.blocks.indexed) b: i};
  final values = <HirValue, int>{};
  for (final b in function.blocks) {
    for (final v in [...b.parameters, ...b.instructions]) {
      values[v] = values.length;
    }
  }
  final body = <Object?>[function.result, function.checksStack];
  void inputs(List<HirValue> inputs) {
    body.add(inputs.length);
    for (final value in inputs) {
      body.add(values[value]!);
    }
  }

  void operation(HirInstruction op) {
    body.addAll([op.runtimeType, op.type, _operand(op, layout)]);
    inputs(op.inputs);
    if (op is HirCalling) {
      for (var place = op.place; place != null; place = place.outer) {
        body.add((place.function, place.uri, place.line));
      }
      body.add(null);
    }
  }

  for (final block in function.blocks) {
    body.add(block.parameters.length);
    for (final parameter in block.parameters) {
      body.add(parameter.type);
    }
    body.add(block.instructions.length);
    block.instructions.forEach(operation);
    final end = block.terminator!;
    body.add(end.runtimeType);
    switch (end) {
      case HirInvoke(:final call):
        operation(call);
      case HirJump() ||
          HirBranch() ||
          HirReturn() ||
          HirThrow() ||
          HirExit() ||
          HirUnreachable():
        inputs(end.inputs);
    }
    for (final edge in end.edges) {
      body.add(blocks[edge.target]!);
      inputs(edge.arguments);
    }
  }
  return body;
}

/// What the operation does beyond reading its inputs. Refinements and bounds
/// have already done their work when HIR is lowered.
Object? _operand(HirInstruction op, ObjectLayout layout) => switch (op) {
  HirNull() || HirLength() || HirRefine() => null,
  HirConst(value: final double d) => _bits(d),
  HirConst(:final value) => value,
  HirClassNumber(:final target) ||
  HirNew(:final target) ||
  HirNewArray(:final target) ||
  HirBox(:final target) => target,
  HirCall(:final target) => target,
  HirHasClass(:final target, :final mayBeInteger) => (target, mayBeInteger),
  HirNativeFunction(:final name) => name,
  HirStatic(:final object) => object,
  HirLoadGlobal(:final global) || HirStoreGlobal(:final global) => global,
  HirLoadElement(:final element) || HirStoreElement(:final element) => element,
  HirUnbox(:final field) => field,
  HirLoad(:final field) ||
  HirStore(:final field) => (layout.offsetOf(field), field.type),
  HirIntBinary(:final operator) => operator,
  HirFloatBinary(:final operator) => operator,
  HirBoolBinary(:final operator) => operator,
  HirUnary(:final operator) => operator,
  HirIsInstance(:final test) => test,
  HirVirtualCall(:final selector) => selector,
  HirPacked(:final op) => op,
  HirMachine(:final op) => op,
  HirCompare(:final relation) => relation,
};

int _bits(double d) => (ByteData(8)..setFloat64(0, d)).getInt64(0);
