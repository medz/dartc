part of '../dartc_optimize.dart';

/// When a word travels only through joins to the same pure projection,
/// carry the projected scalar instead. This includes loop-carried captures.
/// Every source and every observer of a connected group must agree.
MirFunction projectGeneralWords(
  MirFunction body,
  Map<Declaration, MirFunction> functions,
  int? Function(String) constantTag,
) {
  if (body.has(.classTag)) {
    body = _nonNullPaths(body, constantTag: constantTag);
  }
  if (!body.callees.any((id) => functions[id]?.parameters.length == 1)) {
    return body;
  }
  final observers = <ValueId, List<(ValueId, MirFunction)>>{};
  final seen = <ValueId>{...body.parameters};
  for (final b in body.blocks) {
    for (final (id, op) in b.definitions) {
      if (op case StaticCall(:final target, arguments: [final word])
          when op.signature.references.contains(0) &&
              !op.signature.returnsReference &&
              !op.signature.returnsLanes) {
        final f = functions[target];
        if (f != null && f.parameters.length == 1) {
          (observers[word] ??= []).add((id, f));
          continue;
        }
      }
      op.inputs.forEach(seen.add);
    }
    if (b.end case Return(:final value)) seen.add(value);
    if (b.end case Branch(:final condition)) seen.add(condition);
  }
  if (observers.isEmpty) return body;
  final links = _linksOf(body);
  final replacements = <ValueId, List<(ValueId, MirOp)>>{};
  final aliases = <ValueId, ValueId>{};
  final visited = <ValueId>{};
  group:
  for (final word in observers.keys) {
    if (!visited.add(word)) continue;
    final queue = [word];
    for (var i = 0; i < queue.length; i++) {
      for (final other in links[queue[i]] ?? const <ValueId>[]) {
        if (visited.add(other)) queue.add(other);
      }
    }
    final consumer = observers[word]!.first.$2;
    final values = <ValueId, int>{}, moves = <ValueId, ValueId>{};
    for (final id in queue) {
      if (seen.contains(id)) continue group;
      for (final (call, f)
          in observers[id] ?? const <(ValueId, MirFunction)>[]) {
        if (f != consumer) continue group;
        moves[call] = id;
      }
      final origin = body.operations[id];
      if (origin == null) continue; // A join, checked on every incoming edge.
      final folded = _project(consumer, origin, constantTag);
      if (folded == null) continue group;
      if (folded.literal case final n?) {
        values[id] = n;
      } else {
        moves[id] = folded.source!;
      }
    }
    aliases.addAll(moves);
    for (final MapEntry(:key, :value) in values.entries) {
      replacements[key] = [(key, IntLiteral(value))];
    }
  }
  if (aliases.isEmpty) return body;
  return _substitute(body, replacements, body.valueLimit, aliases: aliases);
}

/// The values passed to and from each value along edges.
Map<ValueId, List<ValueId>> _linksOf(MirFunction body) {
  final passed = {
    for (final b in body.blocks)
      for (final Edge(:block, :arguments) in b.end.edges)
        if (arguments.isNotEmpty) ...body.blockTable[block]!.parameters,
  };
  final links = <ValueId, List<ValueId>>{};
  for (final to in passed) {
    for (final from in body.arguments[to]!) {
      (links[from] ??= []).add(to);
      (links[to] ??= []).add(from);
    }
  }
  return links;
}

/// Follow only branches decided by the input's tag. No instruction on
/// the selected path can read mutable state, call, allocate or throw.
({int? literal, ValueId? source})? _project(
  MirFunction consumer,
  MirOp origin,
  int? Function(String) constantTag,
) {
  int? tag(GeneralTags t) => switch (origin) {
    ToGeneral(:final from) => switch (from) {
      .integer => t.integer,
      .floating => t.floating,
      .boolean => t.boolean,
    },
    NullLiteral() => t.none,
    ConstantReference(:final symbol) => constantTag(symbol),
    _ => null,
  };
  if (origin is! ToGeneral &&
      origin is! NullLiteral &&
      origin is! ConstantReference) {
    return null;
  }
  final input = consumer.parameters.single;
  final blocks = consumer.blockTable;
  final numbers = <ValueId, int>{};
  final payloads = <ValueId, ValueId>{};
  var b = consumer.blocks.first;
  final visited = <BlockId>{};
  while (visited.add(b.id)) {
    for (final (id, op) in b.definitions) {
      switch (op) {
        case NullLiteral():
          break;
        case IntLiteral(:final value):
          numbers[id] = value;
        case ValueTag(:final value, :final tags) when value == input:
          final n = tag(tags);
          if (n == null) return null;
          numbers[id] = n;
        case IsNull(:final value) when value == input:
          numbers[id] = origin is NullLiteral ? 1 : 0;
        case FromGeneral(:final value, :final to)
            when value == input && origin is ToGeneral && origin.from == to:
          payloads[id] = origin.value;
        case WordEquals(:final left, :final right) ||
            IntAdd(:final left, :final right):
          final a = numbers[left], c = numbers[right];
          if (a == null || c == null) return null;
          numbers[id] = op is IntAdd ? a + c : (a == c ? 1 : 0);
        default:
          return null;
      }
    }
    if (b.end case Return(:final value)) {
      if (numbers[value] case final n?) return (literal: n, source: null);
      if (payloads[value] case final v?) return (literal: null, source: v);
      return null;
    }
    final edge = switch (b.end) {
      Jump(:final edge) => edge,
      Branch(:final condition, :final yes, :final no)
          when numbers.containsKey(condition) =>
        numbers[condition] == 0 ? no : yes,
      _ => null,
    };
    if (edge == null || edge.arguments.isNotEmpty) return null;
    b = blocks[edge.block]!;
  }
  return null;
}
