part of '../dartc_lowering.dart';

enum ListUse() {
  unused,
  length,
  other,
}

/// The largest UTF-8 view that can reach this parameter from the closed MIR
/// graph. An unknown producer or an address-taken callee keeps the general ABI.
int? maxUtf8Argument(
  Iterable<MirFunction> bodies,
  Declaration callee,
  int parameter,
) {
  int? maximum;
  for (final body in bodies) {
    if (!body.callees.contains(callee)) continue;
    final sizes = <ValueId, int>{};
    for (final block in body.blocks) {
      for (final (id, op) in block.definitions) {
        switch (op) {
          case IntegerText():
            sizes[id] = op.maximum;
          case IntToString():
            sizes[id] = maxDecimalBytes;
          case StringLiteral(:final text):
            sizes[id] = utf8.encode(text).length;
          case FunctionReference(:final target) when target == callee:
            return null;
          case StaticCall(:final target, :final arguments)
              when target == callee:
            final bytes = sizes[arguments[parameter]];
            if (bytes == null) return null;
            if (maximum == null || bytes > maximum) maximum = bytes;
          default:
            break;
        }
      }
    }
  }
  return maximum;
}

/// Command arguments admit only observation and forwarding. A closed graph
/// that observes a string also carries the vector alongside the count.
ListUse listUse(MirFunction body, Map<Declaration, Set<int>> signatures) {
  final indices = signatures[body.declaration];
  if (indices == null) return .unused;
  final lists = {for (final i in indices) body.parameters[i]};
  var uses = ListUse.unused;
  for (final block in body.blocks) {
    for (final (_, op) in block.definitions) {
      final allowed = switch (op) {
        ListLength(:final list) => lists.contains(list),
        StaticCall(target: argumentAt, arguments: [final list, final index]) =>
          lists.contains(list) && !lists.contains(index),
        StaticCall(:final target, :final arguments) => arguments.indexed.every(
          (arg) =>
              lists.contains(arg.$2) ==
              (signatures[target]?.contains(arg.$1) ?? false),
        ),
        _ => !mirInputs(op).any(lists.contains),
      };
      if (!allowed) return .other;
      if (op is ListLength ||
          op is StaticCall && op.arguments.any(lists.contains)) {
        uses = .length;
      }
    }
    if (block.end case Return(:final value) when lists.contains(value)) {
      return .other;
    }
    if (block.end case Branch(:final condition)
        when lists.contains(condition)) {
      return .other;
    }
    if (block.end.edges.any((e) => e.arguments.any(lists.contains))) {
      return .other;
    }
  }
  return uses;
}
