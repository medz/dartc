part of '../dartc_optimize.dart';

/// A text of one unit is equal to another, or to a constant of one unit, where
/// their units are. Such a comparison needs neither text.
MirFunction _compareUnits(MirFunction body) {
  // Few functions compare texts. The others are not to be rebuilt.
  if (!_comparesTexts(body)) return body;
  final operations = body.operations;
  ValueId? unitOf(ValueId text) => switch (operations[text]) {
    StaticCall(target: unitText, arguments: [final unit]) => unit,
    _ => null,
  };
  int? constantUnit(ValueId text) => switch (operations[text]) {
    ConstantReference(text: final constant?) when constant.length == 1 =>
      constant.codeUnitAt(0),
    _ => null,
  };
  final names = _Fresh(body), compared = <ValueId>{};
  final blocks = <BasicBlock<MirOp>>[
    for (final b in body.blocks)
      b.changed(
        definitions: [
          for (final (id, op) in b.definitions)
            ...() {
              if (op case StaticCall(
                target: textEquals,
                arguments: [final a, final b],
              )) {
                final left = unitOf(a), right = unitOf(b);
                if (left != null && right != null) {
                  compared.addAll([a, b]);
                  return [(id, WordEquals(left, right))];
                }
                final unit = left ?? right;
                final constant = constantUnit(left == null ? a : b);
                if (unit != null && constant != null) {
                  compared.add(left == null ? b : a);
                  final value = names.value();
                  return [
                    (value, IntLiteral(constant)),
                    (id, WordEquals(unit, value)),
                  ];
                }
              }
              return [(id, op)];
            }(),
        ],
      ),
  ];
  if (compared.isEmpty) return body;
  // A text that only comparisons used is not made.
  final used = {
    for (final b in blocks) ...[
      for (final (_, op) in b.definitions) ...op.inputs,
      ...b.end.inputs,
    ],
  };
  return body.withBlocks(_withoutCalls(blocks, compared.difference(used)));
}

/// [blocks] without the calls [gone]. What waits for an exception of one of them
/// goes on at once.
List<BasicBlock<MirOp>> _withoutCalls(
  List<BasicBlock<MirOp>> blocks,
  Set<ValueId> gone,
) => _reachable([
  for (final b in blocks)
    b.changed(
      definitions: [
        for (final definition in b.definitions)
          if (!gone.contains(definition.$1)) definition,
      ],
      end: switch (b.end) {
        Catch(:final call, :final next) when gone.contains(call) => Jump(next),
        final end => end,
      },
    ),
]);

bool _comparesTexts(MirFunction body) {
  for (final b in body.blocks) {
    for (final (_, op) in b.definitions) {
      if (op case StaticCall(target: textEquals)) return true;
    }
  }
  return false;
}
