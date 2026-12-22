part of 'iterables.dart';

/// The collections whose text is being made, so that one inside itself ends.
final _open = <Object>[];

/// The text that [write] gives for [collection], or [shown] if the collection
/// holds itself.
String collectionText(
  Object collection,
  String shown,
  String Function() write,
) {
  for (var i = 0; i < _open.length; i++) {
    if (identical(_open[i], collection)) return shown;
  }
  _open.add(collection);
  try {
    return write();
  } finally {
    _open.removeLast();
  }
}

/// Every element of [elements] between [left] and [right].
String fullText(Iterable<Object?> elements, String left, String right) =>
    collectionText(
      elements,
      '$left...$right',
      () => '$left${elements.join(', ')}$right',
    );

const _widest = 80;
const _most = 100;

/// Some elements: at least the first three, and the last two if the iterable
/// has fewer than [_most].
String shortText(Iterable<Object?> elements, String left, String right) =>
    collectionText(elements, '$left...$right', () {
      final parts = _partsOf(elements.iterator);
      return '$left${parts.join(', ')}$right';
    });

List<String> _partsOf(Iterator<Object?> rest) {
  final parts = <String>[];
  // The brackets and one separator less than there are parts.
  var width = 0;
  while (width < _widest || parts.length < 3) {
    if (!rest.moveNext()) return parts;
    final part = '${rest.current}';
    parts.add(part);
    width += part.length + 2;
  }

  // Only the last two of the others show.
  var count = parts.length;
  Object? last;
  Object? beforeLast;
  while (rest.moveNext()) {
    if (++count > _most) return _shorten(parts, width, const ['...']);
    beforeLast = last;
    last = rest.current;
  }
  return switch (count - parts.length) {
    0 => parts,
    1 => parts..add('$last'),
    2 => parts..addAll(['$beforeLast', '$last']),
    _ => _shorten(parts, width, ['...', '$beforeLast', '$last']),
  };
}

/// Drops parts from the end until [ending] fits, but keeps the first three.
List<String> _shorten(List<String> parts, int width, List<String> ending) {
  var total = width;
  for (final part in ending) {
    total += part.length + 2;
  }
  while (total > _widest && parts.length > 3) {
    total -= parts.removeLast().length + 2;
  }
  return parts..addAll(ending);
}

String mapText(Map<Object?, Object?> map) => collectionText(map, '{...}', () {
  final out = StringBuffer('{');
  var separator = '';
  map.forEach((key, value) {
    out
      ..write(separator)
      ..write(key)
      ..write(': ')
      ..write(value);
    separator = ', ';
  });
  out.write('}');
  return out.toString();
});
