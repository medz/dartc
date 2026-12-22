part of 'core.dart';

abstract final class String implements Comparable<String>, Pattern {
  external factory String.fromCharCodes(
    Iterable<int> charCodes, [
    int start = 0,
    int? end,
  ]);
  external factory String.fromCharCode(int charCode);
  external const factory String.fromEnvironment(
    String name, {
    String defaultValue = "",
  });
  String operator [](int index);
  int codeUnitAt(int index);
  int get length;
  int get hashCode;
  bool operator ==(Object other);
  int compareTo(String other);
  bool endsWith(String other);
  bool startsWith(Pattern pattern, [int index = 0]);
  int indexOf(Pattern pattern, [int start = 0]);
  int lastIndexOf(Pattern pattern, [int? start]);
  bool get isEmpty;
  bool get isNotEmpty;
  String operator +(String other);
  String substring(int start, [int? end]);
  String trim();
  String trimLeft();
  String trimRight();
  String operator *(int times);
  String padLeft(int width, [String padding = ' ']);
  String padRight(int width, [String padding = ' ']);
  bool contains(Pattern other, [int startIndex = 0]);
  String replaceFirst(Pattern from, String to, [int startIndex = 0]);
  String replaceFirstMapped(
    Pattern from,
    String replace(Match match), [
    int startIndex = 0,
  ]);
  String replaceAll(Pattern from, String replace);
  String replaceAllMapped(Pattern from, String Function(Match match) replace);
  String replaceRange(int start, int? end, String replacement);
  List<String> split(Pattern pattern);
  String splitMapJoin(
    Pattern pattern, {
    String Function(Match)? onMatch,
    String Function(String)? onNonMatch,
  });
  List<int> get codeUnits;
  Runes get runes;
  String toLowerCase();
  String toUpperCase();
}

final class Runes extends Iterable<int> {
  final String string;

  Runes(this.string);
  external RuneIterator get iterator;
  external int get last;
}

final class RuneIterator implements Iterator<int> {
  external String get string;
  external RuneIterator(String string);
  external RuneIterator.at(String string, int index);
  external int get rawIndex;
  external void set rawIndex(int rawIndex);
  external void reset([int rawIndex = 0]);
  external int get current;
  external int get currentSize;
  external String get currentAsString;
  external bool moveNext();
  external bool movePrevious();
}
