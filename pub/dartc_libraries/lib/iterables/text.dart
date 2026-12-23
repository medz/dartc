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
    if (++count > _most) {
      _shorten(parts, width + 5);
      return parts..add('...');
    }
    beforeLast = last;
    last = rest.current;
  }
  final more = count - parts.length;
  if (more == 0) return parts;
  if (more == 1) return parts..add('$last');
  final end = '$last', beforeEnd = '$beforeLast';
  if (more > 2) {
    _shorten(parts, width + beforeEnd.length + end.length + 9);
    parts.add('...');
  }
  return parts
    ..add(beforeEnd)
    ..add(end);
}

/// Drops parts from the end until all of the [width] fits, but keeps the first
/// three.
void _shorten(List<String> parts, int width) {
  while (width > _widest && parts.length > 3) {
    width -= parts.removeLast().length + 2;
  }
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
