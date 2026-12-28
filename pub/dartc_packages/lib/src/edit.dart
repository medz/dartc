import 'dart:convert';

import '../yaml.dart';
import 'pubspec.dart';

/// Where a package is in a text, or belongs. The head is where the lines of
/// its section start, or -1 without one.
typedef _Place = ({
  int head,
  int start,
  int end,
  String indent,
  bool isThere,
  bool isAlone,
});

/// Changes to the text of a `pubspec.yaml`, which leave all other lines as the
/// user wrote them.
extension type PubspecText(String text) {
  /// What [section] says about each package in it.
  Map<Object?, Object?> packagesIn(String section) =>
      switch (valueInYaml(text, section)) {
        final Map<Object?, Object?> all => all,
        _ => const {},
      };

  /// This with [value] for the package [name] in [section]. A new one takes its
  /// place by the alphabet, if the others have theirs.
  PubspecText having(String section, String name, Object value) {
    final place = _placeOf(section, name);
    final made = StringBuffer(place.head < 0 ? '$section:\n' : '');
    _write(made, '${place.indent}$name:', value, place.indent);
    var lines = '$made';
    if (place.isThere) {
      final old = text.substring(place.start, place.end);
      if (_comment.firstMatch(old)?[1] case final comment?) {
        lines = lines.replaceFirst('\n', '$comment\n');
      }
    }
    return _replaced(place, lines, section, name, value);
  }

  /// This with [version] for the package [name], which [section] has.
  PubspecText needing(String section, String name, String version) {
    if (packagesIn(section)[name] is! Map) {
      return having(section, name, version);
    }
    final place = _placeOf(section, name);
    final old = _version
        .allMatches(text.substring(0, place.end), place.start)
        .firstOrNull;
    if (old == null) _refuse(section);
    final start = old.start + old[1]!.length;
    final made = _replaced(
      (
        head: place.head,
        start: start,
        end: old.end,
        indent: '',
        isThere: true,
        isAlone: false,
      ),
      version,
      section,
      name,
      null,
    );
    return switch (made.packagesIn(section)[name]) {
      {'version': final now} when now == version => made,
      _ => _refuse(section),
    };
  }

  /// This without the package [name] in [section], and without that if it has
  /// no other.
  PubspecText without(String section, String name) =>
      _replaced(_placeOf(section, name), '', section, name, null);

  /// A comment at the end of the first line.
  static final _comment = RegExp(r'^[^\n]*?([ \t]+#[^\r\n]*)');
  static final _version = RegExp(
    r'''(^[^#\n]*?[\s{,]version[ \t]*:[ \t]*)(?:"[^"\n]*"|'[^'\n]*'|[^\s#,}]+(?:[ \t]+[^\s#,}]+)*)''',
    multiLine: true,
  );
  static final _line = RegExp(r'^( *)([^\s#][^\n]*)(?:\n|$)', multiLine: true);

  _Place _placeOf(String section, String name) {
    final head = RegExp(
      '^$section[ \t]*:[ \t]*(?:#[^\n]*)?\r?(?:\n|\$)',
      multiLine: true,
    ).firstMatch(text);
    if (head == null) {
      final end = text.length;
      return (
        head: -1,
        start: end,
        end: end,
        indent: '  ',
        isThere: false,
        isAlone: false,
      );
    }
    String? indent;
    var before = '', count = 0, isSorted = true;
    var start = -1, end = -1, place = head.end, last = head.end;
    for (final line in _line.allMatches(text, head.end)) {
      final column = line[1]!;
      if (column == '') break;
      if (column == (indent ??= column)) {
        final own = line[2]!.split(':').first.replaceAll(_quotes, '').trim();
        count++;
        if (before.compareTo(own) > 0) isSorted = false;
        before = own;
        if (own == name) start = line.start;
      }
      last = line.end;
      if (before == name) end = last;
      if (before.compareTo(name) < 0) place = last;
    }
    if (!isSorted) place = last;
    return (
      head: head.start,
      start: start < 0 ? place : start,
      end: start < 0 ? place : end,
      indent: indent ?? '  ',
      isThere: start >= 0,
      isAlone: count == 1,
    );
  }

  static final _quotes = RegExp('["\']');

  /// This with [lines] at [place]. YAML has more ways to write a mapping than
  /// this knows, so what comes out has to say what it should: [value] for the
  /// package [name], unless that is null, and the same as before for others.
  PubspecText _replaced(
    _Place place,
    String lines,
    String section,
    String name,
    Object? value,
  ) {
    final isEmpty = lines == '' && place.isAlone;
    final isInLine = place.start > 0 && text[place.start - 1] != '\n';
    if (isInLine && !place.isThere) lines = '\n$lines';
    final made = PubspecText(
      text.replaceRange(
        isEmpty ? place.head : place.start,
        place.end,
        text.contains('\r\n') ? lines.replaceAll('\n', '\r\n') : lines,
      ),
    );
    var isRight = false;
    try {
      final after = made.packagesIn(section);
      isRight =
          (value == null || '${after[name]}' == '$value') &&
          (lines == '') != after.containsKey(name);
      for (final MapEntry(:key, :value) in packagesIn(section).entries) {
        if (key != name && '${after[key]}' != '$value') isRight = false;
      }
    } on FormatException {
      // It has the section twice, or in another form.
    }
    return isRight ? made : _refuse(section);
  }

  static Never _refuse(String section) => throw PackageFailure(
    'The $section of pubspec.yaml have a form that dartc cannot change. '
    'Write each package on a line of its own.',
  );

  static void _write(
    StringBuffer to,
    String key,
    Object? value,
    String indent,
  ) {
    if (value is Map<Object?, Object?>) {
      to.write('$key\n');
      for (final MapEntry(:key, :value) in value.entries) {
        _write(to, '$indent  $key:', value, '$indent  ');
      }
      return;
    }
    final text = '$value';
    final isPlain =
        _plain.hasMatch(text) && valueInYaml('a: $text', 'a') == value;
    to.write('$key ${isPlain ? text : jsonEncode(text)}\n');
  }

  static final _plain = RegExp(r'^[\^\w./~][\w^./~+@:-]*$');
}
