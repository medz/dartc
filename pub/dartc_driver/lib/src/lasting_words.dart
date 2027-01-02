part of '../dartc_driver.dart';

/// Which word is where, and the places without one, of which the first are for
/// those that the collector looks at.
typedef _WordPlaces = (Map<BindingWord, int>, List<int>, List<int>);

/// The places of the words of all variables, which keep them while the program
/// changes. The traced ones come first, and both have room for more.
final class _LastingWords(final int _traced, final int _others) {
  final _places = <BindingWord, int>{};
  late final _freeTraced = [for (var i = _traced - 1; i >= 0; i--) i];
  late final _freeOthers = [for (var i = _others - 1; i >= 0; i--) _traced + i];

  List<int> _freeFor(BindingWord word) =>
      word.traced ? _freeTraced : _freeOthers;

  _WordPlaces get places => ({..._places}, [..._freeTraced], [..._freeOthers]);

  void goBack(_WordPlaces old) {
    _places
      ..clear()
      ..addAll(old.$1);
    for (final (free, old) in [(_freeTraced, old.$2), (_freeOthers, old.$3)]) {
      free
        ..clear()
        ..addAll(old);
    }
  }

  bool has(Set<BindingWord> words) => words.every(_places.containsKey);

  /// The places of [words].
  static _LastingWords around(Set<BindingWord> words) {
    int room(int count) => count + count ~/ 2 + 256;
    final traced = words.where((w) => w.traced).length;
    return _LastingWords(room(traced), room(words.length - traced))
      ..take(words);
  }

  /// Gives each of [words] a place, and takes those of others. False if there is
  /// not enough room.
  bool take(Set<BindingWord> words) {
    _places.removeWhere((word, place) {
      if (words.contains(word)) return false;
      _freeFor(word).add(place);
      return true;
    });
    for (final word in words) {
      if (_places.containsKey(word)) continue;
      final free = _freeFor(word);
      if (free.isEmpty) return false;
      _places[word] = free.removeLast();
    }
    return true;
  }

  _Bindings bindings(
    Map<Declaration, List<({int bits, String? reference})>> initial,
  ) {
    final words = List<({int bits, String? reference})>.filled(
      _traced + _others,
      (bits: 0, reference: null),
    );
    _places.forEach((word, place) {
      if (initial[word.getter]?[word.lane] case final given?) {
        words[place] = given;
      }
    });
    return _Bindings(
      _places.map((word, place) => MapEntry(word, 8 * place)),
      words,
      traced: _traced,
      isPlain: true,
    );
  }
}
