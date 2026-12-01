/// A straight run of instructions with one entry and one final transfer.
abstract base class BasicBlock<P, I, T extends Object>(Iterable<P> parameters) {
  final List<P> parameters = .unmodifiable(parameters);
  final List<I> instructions = [];
  T? terminator;

  /// Appends [instruction] and returns it for later uses.
  V add<V extends I>(V instruction) {
    _checkOpen();
    instructions.add(instruction);
    return instruction;
  }

  /// Finishes this block.
  void end(T terminator) {
    _checkOpen();
    this.terminator = terminator;
  }

  void _checkOpen() {
    if (terminator != null) throw StateError('The block has already ended.');
  }
}

/// A transfer to [target], supplying its trailing parameters.
final class BlockEdge<B, V>(
  final B target, [
  Iterable<V> arguments = const [],
]) {
  final List<V> arguments = .unmodifiable(arguments);
}
