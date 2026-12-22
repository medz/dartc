part of '../dartc_frontend.dart';

/// Calls of one of many members through a table of functions by class.
extension on _Builder {
  /// Whether a table of [targets] by tag takes less than comparisons of tags,
  /// each with a call. Three comparisons that lead to a direct call are also
  /// as fast as the loads of an indirect one.
  bool _needsTable(List<_Class> classes, List<_Member> targets) {
    var calls = 1;
    for (var i = 1; i < targets.length; i++) {
      if (targets[i] != targets[i - 1]) calls++;
    }
    const comparison = 8, call = 8, word = 8, indirect = 24;
    return calls > 8 &&
        (classes.last.tag - classes.first.tag + 1) * word + indirect <
            calls * (comparison + call);
  }

  /// Calls the one of [targets] for the class of [self]. A function for each
  /// takes the [args] as they are here and gives a [result].
  _Typed _callSelected(
    _Typed self,
    List<_Argument> args,
    String key,
    List<_Member> targets,
    _Kind result,
  ) {
    final kind = self.kind as _Instances, classes = kind.classes;
    final first = classes.first.tag;
    final sharing = <_Member, List<_Class>>{};
    for (final (i, c) in classes.indexed) {
      (sharing[targets[i]] ??= []).add(c);
    }
    final kinds = [kind, for (final a in args) a.value.kind];
    final byTag = <int, Declaration>{};
    for (final MapEntry(key: member, value: own) in sharing.entries) {
      final Declaration id = (
        library: 'dartc:members',
        name: '${kind.key}.$key ${result.key} of ${own.first.tag}',
      );
      _deferred(id, kinds, result, (f, words) {
        f._bounding(member.routine);
        final given = [
          for (final (i, a) in args.indexed)
            (name: a.name, value: words[i + 1]),
        ];
        final receiver = words.first.as(f._shared(own, member));
        return f._as(f._access(member, receiver, given), result);
      });
      for (final c in own) {
        byTag[c.tag] = id;
      }
    }
    final index = _define(
      IntSubtract(_define(ClassTag(self.word)), _literal(first)),
    );
    // No object has a tag without a class here.
    final function = _define(
      SelectedFunction(index, [
        for (var tag = first; tag <= classes.last.tag; tag++)
          byTag[tag] ?? byTag[first]!,
      ]),
    );
    return _resultOf(
      Invoke(function, [
        ...self.lanes,
        for (final a in args) ...a.value.lanes,
      ], signature: _callSignature(kinds, result)),
      result,
    );
  }
}
