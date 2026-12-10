/// Checks what text cites as language requirements and official divergences.
///
/// It uses only `dart:` libraries, so `tool/ci.dart` can run it before the
/// workspace is resolved.
library;

import 'dart:convert';
import 'dart:io';

const _language = 'third_party/language';

final _specLink = RegExp(
  r'https://github\.com/dart-lang/language/(?:blob|tree)/'
  r'([^/\s]+)/([^\s#)>]+)(?:#([^\s)>]+))?',
);
final _lines = RegExp(r'^L([1-9]\d*)(?:-L([1-9]\d*))?$');
final _official = RegExp(r'^// official:[ \t]*(.*)$');
final _reference = RegExp(
  r'(?:https://github\.com/[\w.-]+/[\w.-]+/(?:issues|pull|blob)/[^\s)]+'
  r'|(?:[\w.-]+/[\w.-]+)?#[1-9]\d*|(?:runtime|pkg|sdk)/[\w./-]+)',
);
final _version = RegExp(r'\bDart(?: SDK)?\s+\d+(?:\.\d+)*');

/// Cites the language sources that the checkout pins.
final class Citations._(
  /// The pinned language revision.
  final String revision,
) {
  final _lineCounts = <String, int?>{};

  /// Reads the revision that the checkout pins and has checked out.
  static Citations pinned() {
    final pinned = _git(['rev-parse', 'HEAD:$_language']);
    final checkedOut = _git(['-C', _language, 'rev-parse', 'HEAD']);
    if (pinned != checkedOut) {
      throw StateError('Check out the pinned revision $pinned in $_language.');
    }
    return Citations._(pinned);
  }

  /// The problems in [text], named by [label] and line. Only [isProgram] text
  /// explains official divergences with `// official:` comments.
  Iterable<String> check(
    String text,
    String label, {
    bool isProgram = false,
  }) sync* {
    for (final (index, line) in text.split('\n').indexed) {
      final at = '$label:${index + 1}';
      for (final link in _specLink.allMatches(line)) {
        if (_problem(link[1]!, link[2]!, link[3]) case final problem?) {
          yield '$at: $problem';
        }
      }
      if (_official.firstMatch(line) case final official? when isProgram) {
        final told = official[1]!;
        final explanation = told
            .replaceAll(_reference, '')
            .replaceAll(_version, '');
        if (!_reference.hasMatch(told) ||
            !explanation.contains(RegExp('[A-Za-z]'))) {
          yield '$at: explain the official SDK divergence and cite its issue '
              'or source';
        }
      }
    }
  }

  String? _problem(String cited, String path, String? anchor) {
    if (path != 'specification/dartLangSpec.tex' &&
        !path.startsWith('accepted/')) {
      return null;
    }
    if (cited != revision) {
      return 'cite the pinned Dart language revision $revision';
    }
    final numbers = _lines.firstMatch(anchor ?? '');
    if (numbers == null) return 'give the line or line range for $path';
    final start = int.parse(numbers[1]!);
    final end = int.parse(numbers[2] ?? numbers[1]!);
    final count = _lineCounts.putIfAbsent(path, () => _lineCount(path));
    if (count == null) {
      return '$path does not exist at the pinned language revision';
    }
    return start <= end && end <= count ? null : '$anchor is outside $path';
  }

  int? _lineCount(String path) {
    final shown = Process.runSync('git', [
      '-C',
      _language,
      'show',
      '$revision:$path',
    ]);
    return shown.exitCode == 0
        ? const LineSplitter().convert('${shown.stdout}').length
        : null;
  }
}

String _git(List<String> arguments) {
  final result = Process.runSync('git', arguments);
  if (result.exitCode != 0) throw StateError('${result.stderr}');
  return '${result.stdout}'.trim();
}
