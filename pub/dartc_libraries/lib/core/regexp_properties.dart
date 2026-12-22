part of 'core.dart';

/// The bounds of the characters with the property that is between the braces of
/// `\p{…}`, or null if there is none with this name.
List<int>? _propertyBounds(String text) {
  final equals = text.indexOf('=');
  if (equals < 0) {
    return _categoryBounds(text) ??
        _boundsOfName(text, _propertyNames, _propertySets);
  }
  final value = text.substring(equals + 1);
  switch (text.substring(0, equals)) {
    case 'General_Category' || 'gc':
      return _categoryBounds(value);
    case 'Script' || 'sc':
      return _boundsOfName(value, _scriptNames, _scriptSets);
    case 'Script_Extensions' || 'scx':
      final index = _indexOfName(value, _scriptNames);
      if (index < 0) return null;
      final set = _wordAt(_scriptExtensionSets, index);
      return _readBounds(set == '-' ? _wordAt(_scriptSets, index) : set);
    default:
      return null;
  }
}

/// A category, or one that is the union of others, whose names follow an `=`.
List<int>? _categoryBounds(String name) {
  final index = _indexOfName(name, _categoryNames);
  if (index < 0) return null;
  final names = _wordAt(_categoryNames, index), equals = names.indexOf('=');
  if (equals < 0) return _readBounds(_wordAt(_categorySets, index));
  return _unionOf([
    for (final part in names.substring(equals + 1).split('+'))
      ..._categoryBounds(part)!,
  ]);
}

List<int>? _boundsOfName(String name, String names, String sets) {
  final index = _indexOfName(name, names);
  return index < 0 ? null : _readBounds(_wordAt(sets, index));
}

/// The number of the word in [names] with [name] among its names, or -1.
int _indexOfName(String name, String names) {
  if (name.isEmpty) return -1;
  var word = 0;
  for (var at = 0; at < names.length;) {
    var end = at;
    while (end < names.length && !' ,='.contains(names[end])) {
      end++;
    }
    if (end - at == name.length && names.startsWith(name, at)) return word;
    // What follows an equals sign are no names.
    if (end < names.length && names[end] == '=') end = names.indexOf(' ', end);
    if (end < 0) return -1;
    if (end < names.length && names[end] == ' ') word++;
    at = end + 1;
  }
  return -1;
}

String _wordAt(String words, int index) {
  var at = 0;
  for (var i = 0; i < index; i++) {
    at = words.indexOf(' ', at) + 1;
  }
  final end = words.indexOf(' ', at);
  return words.substring(at, end < 0 ? words.length : end);
}

/// Reads what tool/unicode_properties.dart wrote.
List<int> _readBounds(String text) {
  final result = <int>[];
  var last = 0, digits = 0, power = 1;
  for (var i = 0; i < text.length; i++) {
    final digit = text.codeUnitAt(i) - 40;
    digits += digit % 43 * power;
    power *= 43;
    if (digit < 43) {
      last += digits;
      result.add(last);
      digits = 0;
      power = 1;
    }
  }
  return result;
}
