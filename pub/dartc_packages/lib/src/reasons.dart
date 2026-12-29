part of 'solver.dart';

/// Why terms are never all true.
sealed class const _Reason();

final class const _External(final String text) extends _Reason;
final class const _NoVersions() extends _Reason;
final class const _Rivals() extends _Reason;
final class const _Needs() extends _Reason;
final class const _Derived(
  final _Conflict<Object?> one,
  final _Conflict<Object?> other,
) extends _Reason;

/// Tells in sentences why [conflict] leaves no versions for [root].
String _tell(_Conflict<Object?> conflict, Object root) {
  final lines = <String>[], told = <_Conflict<Object?>>{};
  String? last;
  void tell(_Conflict<Object?> conflict) {
    final reason = conflict.reason;
    if (reason is! _Derived || !told.add(conflict)) return;
    tell(reason.one);
    tell(reason.other);
    final causes = {_say(reason.one, root), _say(reason.other, root)}
      ..removeWhere((text) => text.isEmpty);
    final result = _isDone(conflict, root)
        ? 'there are no versions that fit together'
        : _say(conflict, root);
    if (causes.length == 1 && causes.single == result) return;
    final goesOn = causes.length > 1 && causes.remove(last);
    lines.add(
      '${goesOn ? 'And because' : 'Because'} ${causes.join(' and ')}, $result.',
    );
    last = result;
  }

  tell(conflict);
  // What the user asks for is known, so the reason is enough if it is alone.
  if (lines.length == 1) {
    if (conflict.reason case _Derived(:final one, :final other)) {
      for (final (reason, need) in [(one, other), (other, one)]) {
        if (reason.reason case _External() || _NoVersions()
            when need.reason is _Needs && need.terms.containsKey(root)) {
          final text = _say(reason, root);
          return '${text.replaceFirst('there', 'There')}.';
        }
      }
    }
  }
  return lines.isEmpty ? '${_say(conflict, root)}.' : lines.join('\n');
}

bool _isDone(_Conflict<Object?> conflict, Object root) =>
    conflict.terms.keys.every((package) => package == root);

String _say(_Conflict<Object?> conflict, Object root) {
  String name(Object? package, Versions versions) =>
      package == root || versions.isAny
      ? '$package'
      : '$package ${versions.told}';
  final chosen = <String>[], needed = <String>[];
  for (final MapEntry(key: package, value: term) in conflict.terms.entries) {
    // What is not possible with the root is not possible.
    final goesWithout =
        package == root &&
        conflict.terms.length > 1 &&
        conflict.terms.values.every((term) => !term.orNone);
    if (goesWithout) continue;
    if (term.orNone) {
      needed.add(name(package, term.versions.others));
    } else {
      chosen.add(name(package, term.versions));
    }
  }
  final all = chosen.join(' and ');
  return switch (conflict.reason) {
    _External() when chosen.isEmpty => '',
    _External(:final text) => '$all $text',
    _NoVersions() => 'there is no version of $all',
    _Rivals() => '${conflict.terms.keys.join(' and ')} have the same name',
    _ when chosen.isEmpty => '${needed.join(' or ')} is needed',
    _ when needed.isEmpty && chosen.length > 1 => '$all do not fit together',
    _ when needed.isEmpty => '$all cannot be used',
    _ => '$all needs ${needed.join(' or ')}',
  };
}
