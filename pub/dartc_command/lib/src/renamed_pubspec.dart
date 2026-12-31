/// What stands behind the name of a package in that of a file.
const nameEnds = r'(?=(?:_test)?(?:\.\w+)*\.dart\b)';

/// The [text] of a `pubspec.yaml`, or of what stands in for it, with [name] for
/// the package [old]: as what others depend on, and, if it [isOwn], as its own
/// name and those of its commands.
String renamedPubspec(
  String text,
  String old,
  String name, {
  required bool isOwn,
}) {
  final made = StringBuffer(), script = RegExp('^$old$nameEnds');
  // The keys that lead to a word, each with its column. A bracket is one of
  // them, in column -1.
  final keys = <(int column, String key)>[];
  var depth = 0, at = 0, end = 0, lineStart = 0, startsValue = true;
  while (true) {
    final next = text.indexOf(_visible, at);
    if (next < 0) return '$made${text.substring(end)}';
    final token = _token.matchAsPrefix(text, next)?[0] ?? ':';
    at = next + token.length;
    // A comment is in no mapping, wherever it stands.
    if (token == ':' || token.startsWith('#')) continue;
    final line = next == 0 ? 0 : text.lastIndexOf('\n', next) + 1;
    final startsLine = line > lineStart, column = next - line;
    lineStart = line;
    if (depth == 0 && startsLine) _leave(keys, column);
    if (depth == 0 && startsValue && _blockScalar.hasMatch(token)) {
      final column = keys.isEmpty ? 0 : keys.last.$1;
      at = text.indexOf(RegExp('\n {0,$column}[^ \r\n]'), at);
      if (at < 0) at = text.length;
      startsValue = false;
    } else if ((depth > 0 || startsValue) && (token == '{' || token == '[')) {
      depth++;
      keys.add((-1, ''));
    } else if (depth > 0 && ',}]'.contains(token)) {
      _leave(keys, 0);
      if (token == ',') continue;
      depth--;
      keys.removeLast();
      startsValue = false;
    } else {
      final isKey = text.startsWith(_colon, at);
      if (isKey && depth > 0) _leave(keys, 0);
      final isQuoted = token[0] == '"' || token[0] == "'";
      final word = isQuoted ? token.substring(1, token.length - 1) : token;
      if (_isMeant(
        word == old,
        script.hasMatch('$word.dart'),
        keys,
        isKey,
        isOwn,
      )) {
        final start = isQuoted ? next + 1 : next;
        made
          ..write(text.substring(end, start))
          ..write(name);
        end = start + old.length;
      }
      if (isKey) keys.add((column, word));
      startsValue = isKey || token == '-' && (startsLine || startsValue);
    }
  }
}

/// Whether a word under [keys] begins with the name of the package. It can be
/// that, [isName], or that of a file which is called like it, [isScript].
bool _isMeant(
  bool isName,
  bool isScript,
  List<(int, String)> keys,
  bool isKey,
  bool isOwn,
) {
  if (!isScript) return false;
  final path = [
    for (final (column, key) in keys)
      if (column >= 0) key,
  ];
  if (path.isEmpty) return false;
  return switch (path[0]) {
    'dependencies' ||
    'dev_dependencies' ||
    'dependency_overrides' => isName && isKey && path.length == 1,
    'name' => isName && isOwn && !isKey,
    'executables' => isOwn,
    _ => false,
  };
}

/// Takes the keys of [column] and those behind it from the end of [keys].
void _leave(List<(int, String)> keys, int column) {
  while (keys.isNotEmpty && keys.last.$1 >= column) {
    keys.removeLast();
  }
}

/// A comment, quoted text, a bracket, or a word without quotes. A colon before
/// a space is none of them.
final _token = RegExp(
  r'''#.*|"(?:\\.|[^"\\])*"|'[^']*'|[{}[\],]|'''
  r'''(?:[^\s{}[\],:]|:(?![\s,}\]]|$))+''',
  multiLine: true,
);
final _visible = RegExp(r'\S');
final _colon = RegExp(r'[ \t]*:');
final _blockScalar = RegExp(r'^[|>][-+\d]*$');
