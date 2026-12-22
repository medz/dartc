part of 'core.dart';

/// A failure that callers are expected to handle.
abstract interface class Exception {
  factory Exception([dynamic message]) = _Exception;
}

final class _Exception implements Exception {
  final Object? _message;

  _Exception([this._message]);

  String toString() => _message == null ? 'Exception' : 'Exception: $_message';
}

/// Text or other data that does not have the expected format.
class FormatException implements Exception {
  final String message;
  final dynamic source;
  final int? offset;

  const FormatException([this.message = '', this.source, this.offset]);

  String toString() {
    final start = message.isEmpty
        ? 'FormatException'
        : 'FormatException: $message';
    final text = source;
    final at = offset;
    if (text is! String) {
      return at == null ? start : '$start (at offset $at)';
    }
    if (at == null || at < 0 || at > text.length) {
      final shown = text.length > 78 ? '${text.substring(0, 75)}...' : text;
      return '$start\n$shown';
    }
    return '$start${_context(text, at)}';
  }

  /// The position of [at] and the part of its line around it, marked.
  static String _context(String text, int at) {
    var line = 1;
    var from = 0;
    for (var i = 0; i < at; i++) {
      final unit = text.codeUnitAt(i);
      final isPairedReturn =
          unit == 0x0d && i + 1 < text.length && text.codeUnitAt(i + 1) == 0x0a;
      if ((unit == 0x0a || unit == 0x0d) && !isPairedReturn) {
        line++;
        from = i + 1;
      }
    }
    var to = at;
    while (to < text.length &&
        text.codeUnitAt(to) != 0x0a &&
        text.codeUnitAt(to) != 0x0d) {
      to++;
    }
    final where = line > 1
        ? ' (at line $line, character ${at - from + 1})\n'
        : ' (at character ${at + 1})\n';
    final first = at - from > 36 && to - from > 78 ? at - 36 : from;
    final last = to - first > 78 ? first + 75 : to;
    final before = first > from ? '...' : '';
    final after = last < to ? '...' : '';
    var mark = '^';
    while (mark.length <= before.length + at - first) {
      mark = ' $mark';
    }
    return '$where$before${text.substring(first, last)}$after\n$mark\n';
  }
}

class IntegerDivisionByZeroException implements Exception, UnsupportedError {
  const IntegerDivisionByZeroException();

  String? get message => 'Division resulted in non-finite value';
  StackTrace? get stackTrace => null;

  String toString() => 'IntegerDivisionByZeroException';
}
