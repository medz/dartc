import 'package:dartc_compiler/lir.dart';

/// Builds a function block after block, for code that the lowering writes
/// itself, with branches that leave it and loops.
final class Code([Iterable<LirType> types = const []]) {
  /// The block that instructions go to.
  late LirBlock block = blocks.first;

  final List<LirBlock> blocks = [LirBlock(types)];

  List<LirParameter> get parameters => blocks.first.parameters;

  T add<T extends LirInstruction>(T instruction) => block.add(instruction);

  LirValue number(int value) => add(ConstInt(value));

  LirValue binary(IntOp op, LirValue left, LirValue right) =>
      add(IntBinary(op, left, right));

  LirValue compare(Relation relation, LirValue left, LirValue right) =>
      add(Compare(relation, left, right));

  /// The address [offset] bytes after [base], which may be a number.
  LirValue at(LirValue base, [int offset = 0]) {
    final address = base.type == .ptr ? base : add(Convert(.intToPtr, base));
    return offset == 0 ? address : add(PtrAdd(address, number(offset)));
  }

  LirValue load(Width width, LirValue base, [int offset = 0]) =>
      add(Load(width, at(base), offset: offset));

  void store(Width width, LirValue base, LirValue value, [int offset = 0]) =>
      add(Store(width, at(base), value, offset: offset));

  LirValue integer(LirValue pointer) => add(Convert(.ptrToInt, pointer));

  /// Continues in a new block, which the current one jumps to.
  void _continueIn(LirBlock next) {
    blocks.add(next);
    block = next;
  }

  /// Does what [leave] adds, which ends its block, if [condition] is not 0.
  void leaveIf(LirValue condition, void Function(Code code) leave) {
    final away = LirBlock(), rest = LirBlock();
    block.end(Branch(condition, LirEdge(away), LirEdge(rest)));
    _continueIn(away);
    leave(this);
    _continueIn(rest);
  }

  /// Returns [value] if [condition] is not 0.
  void returnIf(LirValue condition, [LirValue? value]) =>
      leaveIf(condition, (code) => code.block.end(Return(value)));

  /// Does what [body] adds only if [condition] is not 0.
  void when(LirValue condition, void Function() body) {
    final then = LirBlock(), rest = LirBlock();
    block.end(Branch(condition, LirEdge(then), LirEdge(rest)));
    _continueIn(then);
    body();
    block.end(Jump(LirEdge(rest)));
    _continueIn(rest);
  }

  /// Does what [body] adds for each number from 0 to [count].
  void forEach(LirValue count, void Function(LirValue index) body) {
    final head = LirBlock([.i64]), inside = LirBlock(), rest = LirBlock();
    block.end(Jump(LirEdge(head, [number(0)])));
    _continueIn(head);
    final index = head.parameters.single;
    final more = compare(.lt, index, count);
    head.end(Branch(more, LirEdge(inside), LirEdge(rest)));
    _continueIn(inside);
    body(index);
    block.end(Jump(LirEdge(head, [binary(.add, index, number(1))])));
    _continueIn(rest);
  }

  /// Repeats what [body] adds, from [first], while what it gives is not 0.
  ///
  /// [body] is given the value, and gives the next one.
  void whileNotZero(LirValue first, LirValue Function(LirValue value) body) {
    final head = LirBlock([first.type!]), inside = LirBlock();
    final rest = LirBlock();
    block.end(Jump(LirEdge(head, [first])));
    _continueIn(head);
    final value = head.parameters.single;
    final some = value.type == .ptr ? integer(value) : value;
    head.end(Branch(some, LirEdge(inside), LirEdge(rest)));
    _continueIn(inside);
    final next = body(value);
    block.end(Jump(LirEdge(head, [next])));
    _continueIn(rest);
  }

  /// The function of what was added, which has ended.
  LirFunction function(String name, LirSignature signature) =>
      LirFunction(name, signature, blocks);
}
