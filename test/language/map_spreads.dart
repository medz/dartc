import 'dart:collection';

class Texts extends MapBase<int, String> {
  final _texts = {3: 'three'};
  @override
  Iterable<int> get keys => _texts.keys;
  @override
  String? operator [](Object? key) => _texts[key];
  @override
  void operator []=(int key, String value) => _texts[key] = value;
  @override
  String? remove(Object? key) => _texts.remove(key);
  @override
  void clear() => _texts.clear();
}

void main() {
  final numbers = {1: 2};
  print({...numbers, ...Texts()});
}
