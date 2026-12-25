part of '../dartc_optimize.dart';

/// Where a function that many others call takes in what it calls outside of
/// loops too. A program makes most of its calls in few functions, and nothing
/// that the code tells finds those as well as how many call them.
final class _BusyFunctions(final Map<Declaration, int> _callers) {
  final _grown = <Declaration>{};

  /// How many operations [function] can take in, which it does once.
  int roomIn(MirFunction function) => hasGrown(function.declaration)
      ? 0
      : (_callers[function.declaration] ?? 0) ~/ _callersForEach;

  /// The callers that each of them needs.
  static const _callersForEach = 4;

  /// Notes that [function] grew. Its callers were not judged by what it is now,
  /// so none takes in the rest with it.
  void grow(MirFunction function) => _grown.add(function.declaration);

  bool hasGrown(Declaration id) => _grown.contains(id);
}
