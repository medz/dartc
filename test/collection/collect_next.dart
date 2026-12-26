import '../support/no_collector.dart'
    if (dart.library.dartc.collector) 'dart:dartc.collector';

/// What only a full collection frees: it has outlived many others.
List<Object>? _old;

List<Object> _make(int count) => [
  for (var i = 0; i < count; i++) [i],
];

/// Calls itself first, so that no caller keeps what this one has.
WeakReference<List<Object>> _grow(int calls) {
  if (calls > 0) return _grow(calls - 1);
  final old = _make(3000);
  _old = old;
  for (var i = 0; i < 6; i++) {
    if (_make(3000).length != 3000) print('lost');
  }
  return WeakReference(old);
}

/// Makes enough for a collection, and too little for a full one to be due.
void _go(int calls) {
  if (calls > 0) return _go(calls - 1);
  print(_make(12000).length);
}

void main() {
  print(const bool.fromEnvironment('dart.library.dartc.collector'));
  final weak = _grow(3);
  _old = null;
  collectNext();
  _go(3);
  print(weak.target == null);
}
