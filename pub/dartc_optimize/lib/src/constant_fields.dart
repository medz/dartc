part of '../dartc_optimize.dart';

/// A field of an object that is data: the object it names, with its text if
/// that is a String, or else its bits.
typedef ConstantField = ({int bits, String? reference, String? text});

/// Gives each read of a constant object what [fieldOf] finds there. An object
/// that only led to another one then has no reader left.
MirFunction readConstantFields(
  MirFunction body,
  ConstantField? Function(String symbol, int field) fieldOf,
) {
  final constants = <ValueId, String>{}, reads = <(ValueId, ReadField)>[];
  for (final block in body.blocks) {
    for (final (id, op) in block.definitions) {
      if (op case ConstantReference(:final symbol)) constants[id] = symbol;
      if (op is ReadField) reads.add((id, op));
    }
  }
  final found = <ValueId, MirOp>{};
  for (var at = 0; at < reads.length; at++) {
    final (id, read) = reads[at];
    final known = _constant(constants, read, fieldOf);
    if (known == null || found.containsKey(id)) continue;
    found[id] = known;
    if (known case ConstantReference(:final symbol)) {
      constants[id] = symbol;
      reads.addAll(reads.where((r) => r.$2.receiver == id).toList());
    }
  }
  if (found.isEmpty) return body;
  return body.withBlocks([
    for (final block in body.blocks)
      BasicBlock(
        block.id,
        block.parameters,
        [for (final (id, op) in block.definitions) (id, found[id] ?? op)],
        block.end,
        cold: block.cold,
      ),
  ]);
}

MirOp? _constant(
  Map<ValueId, String> constants,
  ReadField read,
  ConstantField? Function(String symbol, int field) fieldOf,
) {
  final symbol = constants[read.receiver];
  final known = symbol == null ? null : fieldOf(symbol, read.field);
  return switch (known) {
    null => null,
    (bits: _, :final reference?, :final text) => ConstantReference(
      reference,
      text: text,
    ),
    // A small number or a boolean keeps its bits in a word that can also hold
    // a reference, which only a read gives.
    (:final bits, reference: _, text: _) when read.reference =>
      bits == 0 ? NullLiteral() : null,
    (:final bits, reference: _, text: _) => IntLiteral(bits),
  };
}
