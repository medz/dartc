/// The [text] of a `pubspec.yaml`, or of what stands in for it, with [name] for
/// the package [old]: as what others depend on, and, if it [isOwn], as its own
/// name and those of its commands.
String renamedPubspec(
  String text,
  String old,
  String name, {
  required bool isOwn,
}) {
  final made = StringBuffer();
  var end = 0;
  for (final word in _wordsOf(text)) {
    if (word.text != old) continue;
    final isMeant = switch (word.parents) {
      ['dependencies' || 'dev_dependencies' || 'dependency_overrides'] =>
        word.isKey,
      ['name'] => isOwn && !word.isKey,
      ['executables', ...] => isOwn,
      _ => false,
    };
    if (!isMeant) continue;
    made
      ..write(text.substring(end, word.start))
      ..write(name);
    end = word.start + old.length;
  }
  return '$made${text.substring(end)}';
}

/// A scalar of YAML, or a part of one, and the keys that lead to it.
typedef _Word = ({String text, int start, bool isKey, List<String> parents});

/// A comment, quoted text, a bracket, or a word without quotes.
final _token = RegExp(
  r'''#.*|"(?:\\.|[^"\\])*"|'[^']*'|[{}[\],]|'''
  r'''(?:[^\s{}[\],:]|:(?![\s,}\]]|$))+''',
  multiLine: true,
);

final _visible = RegExp(r'\S');
final _quote = RegExp('["\']');
final _colon = RegExp(r'[ \t]*:');
final _blockScalar = RegExp(r'[|>][-+\d]*$');

/// The words of [text]. Text in lines or without quotes comes in parts, none of
/// which has other parents than all of it.
Iterable<_Word> _wordsOf(String text) sync* {
  // A bracket stands among the keys as one without a column.
  final keys = <(int column, String key)>[];
  var depth = 0, at = 0, lineStart = 0, startsValue = true;
  void leave() {
    while (keys.isNotEmpty && keys.last.$1 >= 0) {
      keys.removeLast();
    }
  }

  while (true) {
    final next = text.indexOf(_visible, at);
    if (next < 0) return;
    final line = text.lastIndexOf('\n', next) + 1;
    final startsLine = line > lineStart;
    lineStart = line;
    if (depth == 0 && startsLine) {
      while (keys.isNotEmpty && keys.last.$1 >= next - line) {
        keys.removeLast();
      }
    }
    final match = _token.matchAsPrefix(text, next);
    at = match?.end ?? next + 1;
    // A colon.
    if (match == null) continue;
    final token = match[0]!;
    if (token.startsWith('#')) continue;
    if (depth == 0 && startsValue && token.startsWith(_blockScalar)) {
      final column = keys.isEmpty ? 0 : keys.last.$1;
      at = text.indexOf(RegExp('\n {0,$column}[^ \r\n]'), at);
      if (at < 0) return;
      startsValue = false;
      continue;
    }
    if ('{['.contains(token) && (depth > 0 || startsValue)) {
      depth++;
      keys.add((-1, ''));
      continue;
    }
    if (depth > 0 && ',}]'.contains(token)) {
      leave();
      if (token == ',') continue;
      depth--;
      keys.removeLast();
      startsValue = false;
      continue;
    }
    final isQuoted = token.startsWith(_quote);
    final isKey = text.startsWith(_colon, at);
    if (isKey && depth > 0) leave();
    final own = isQuoted ? token.substring(1, token.length - 1) : token;
    yield (
      text: own,
      start: isQuoted ? next + 1 : next,
      isKey: isKey,
      parents: [
        for (final (column, key) in keys)
          if (column >= 0) key,
      ],
    );
    if (isKey) keys.add((next - line, own));
    startsValue = isKey || token == '-' && (startsLine || startsValue);
  }
}
