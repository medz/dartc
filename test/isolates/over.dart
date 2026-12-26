import 'dart:io';

import '../support/no_collector.dart'
    if (dart.library.dartc.collector) 'dart:dartc.collector';

/// A program that says when a peak is over gets the memory back at the next
/// collection, and what it makes later takes no more than it needs.
void main() {
  final kept = _peak(3);
  final most = ProcessInfo.currentRss;
  collectNext();
  print(_most(60) < most ~/ 2);
  print(_peak(3).length + kept.length);
  collectNext();
  print(_most(60) < most ~/ 2);
}

List<Object> _make(int count) => [
  for (var i = 0; i < count; i++) [i],
];

/// Calls itself first, so that no caller keeps what this one has.
List<Object> _peak(int calls) {
  if (calls > 0) return _peak(calls - 1);
  final all = _make(1500000);
  return [for (var i = 0; i < all.length; i += 100000) all[i]];
}

/// The most memory in use while [rounds] times a little is made.
int _most(int rounds) {
  var most = 0;
  for (var i = 0; i < rounds; i++) {
    if (_make(20000).length != 20000) print('lost');
    final now = ProcessInfo.currentRss;
    if (i > rounds ~/ 2 && now > most) most = now;
  }
  return most;
}
