part of '../dartc_frontend.dart';

/// As many targets as comparisons of tags reach without a loss.
const _few = 8;

/// Whether a table of [targets], each with its tag and in the order of that,
/// takes less than comparisons of tags, each with a call. The tags between them
/// take no room, since tables share it. Three comparisons that lead to a direct
/// call are also as fast as the loads of an indirect one.
bool _needsTable(List<(int, Object)> targets) {
  var calls = 1;
  for (var i = 1; i < targets.length; i++) {
    if (targets[i].$2 != targets[i - 1].$2) calls++;
  }
  const comparison = 8, call = 8, place = 4, indirect = 32;
  return calls > _few &&
      targets.length * place + indirect < calls * (comparison + call);
}

extension on LibraryMir {
  /// The body that has [table].
  Declaration _tableOf(FunctionTable table) => _tables[table] ??= () {
    final id = Declaration(library: 'dartc:tables', name: '${_tables.length}');
    signatures?[id] = 0;
    _tableBodies[id] = MirFunction(id, [
      BasicBlock(BlockId(0), const [], [
        (ValueId(0), table),
      ], Return(ValueId(0))),
    ]);
    return id;
  }();
}

/// Calls of one of many functions through a table by tag.
extension on _Builder {
  /// Calls the one of [targets] for the tag of the first of [given]. A function
  /// for each takes these values and gives a [result]. [call] makes the call
  /// there. What is [named] alike shares these functions, whichever targets it
  /// has. They depend on [types], and all take the same words for them.
  _Typed _callSelected<T extends Object>(
    List<(int, T)> targets,
    List<DartType> types,
    Declaration Function(List<DartType> types) named,
    List<_Typed> given,
    _Kind result,
    _Typed Function(
      _Builder f,
      T target,
      List<_Typed> given,
      List<DartType> types,
    )
    call,
  ) {
    final (given: own, :variables, :numbers) = _numbered(types);
    final name = named(own);
    final demand = sources._shared[name] ??= _Demand(numbers);
    final kinds = [for (final v in given) v.kind];
    final tags = <T, List<int>>{};
    for (final (tag, target) in targets) {
      (tags[target] ??= []).add(tag);
    }
    final functions = {
      for (final MapEntry(key: target, value: own) in tags.entries)
        target: Declaration(
          library: name.library,
          name: '${name.name} ${result.key} of ${_tagsKey(own)}',
        ),
    };
    var words = const <_Typed>[];
    for (final MapEntry(key: target, value: id) in functions.entries) {
      final function = _deferred(
        id,
        kinds,
        result,
        (f, words) => f._as(call(f, target, words, own), result),
        demand,
      );
      functions[target] = function.id;
      demand.users.add(function);
      words = _hiddenFor(function, variables);
    }
    final all = [...given, ...words];
    // Nothing here has a tag without a target.
    final first = targets.first.$1;
    final table = sources._tableOf(
      .new(
        [for (final (tag, _) in targets) tag - first],
        [for (final (_, target) in targets) functions[target]!],
      ),
    );
    final tag = _define(ClassTag(given.first.word));
    final function = _define(
      SelectedFunction(_define(IntSubtract(tag, _literal(first))), table),
    );
    return _resultOf(
      Invoke(
        function,
        [for (final v in all) ...v.lanes],
        signature: sources._callSignature([
          for (final v in all) v.kind,
        ], result),
      ),
      result,
    );
  }
}
