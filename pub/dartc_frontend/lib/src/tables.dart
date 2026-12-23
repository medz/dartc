part of '../dartc_frontend.dart';

/// As many targets as comparisons of tags reach without a loss.
const _few = 8;

/// Whether a table of [targets], each with its tag and in the order of that,
/// takes less than comparisons of tags, each with a call. Three comparisons
/// that lead to a direct call are also as fast as the loads of an indirect one.
bool _needsTable(List<(int, Object)> targets) {
  var calls = 1;
  for (var i = 1; i < targets.length; i++) {
    if (targets[i].$2 != targets[i - 1].$2) calls++;
  }
  const comparison = 8, call = 8, word = 8, indirect = 24;
  return calls > _few &&
      (targets.last.$1 - targets.first.$1 + 1) * word + indirect <
          calls * (comparison + call);
}

/// Calls of one of many functions through a table by tag.
extension on _Builder {
  /// Calls the one of [targets] for the tag of the first of [given]. A function
  /// for each, whose name begins with [name], takes these values and gives a
  /// [result]. [call] makes the call there.
  _Typed _callSelected<T extends Object>(
    List<(int, T)> targets,
    Declaration name,
    List<_Typed> given,
    _Kind result,
    _Typed Function(_Builder f, T target, List<_Typed> given) call,
  ) {
    final kinds = [for (final v in given) v.kind];
    final functions = <T, Declaration>{};
    final byTag = <int, Declaration>{};
    for (final (tag, target) in targets) {
      byTag[tag] = functions[target] ??= (
        library: name.library,
        name: '${name.name} ${result.key} of $tag',
      );
    }
    for (final MapEntry(key: target, value: id) in functions.entries) {
      _deferred(
        id,
        kinds,
        result,
        (f, words) => f._as(call(f, target, words), result),
      );
    }
    final first = targets.first.$1, last = targets.last.$1;
    final tag = _define(ClassTag(given.first.word));
    // Nothing here has a tag without a target.
    final function = _define(
      SelectedFunction(_define(IntSubtract(tag, _literal(first))), [
        for (var t = first; t <= last; t++) byTag[t] ?? byTag[first]!,
      ]),
    );
    return _resultOf(
      Invoke(function, [
        for (final v in given) ...v.lanes,
      ], signature: _callSignature(kinds, result)),
      result,
    );
  }
}
