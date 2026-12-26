import 'dart:math';
var sink = 0, dsink = 0.0; var _k = 0;
int k() => _k = (_k * 5 + 7) & 63;
void measure(String name, void Function() run) {
  final watch = Stopwatch(); var best = 1e9; const n = 100000;
  for (var s = 0; s < 40; s++) { watch..reset()..start(); for (var i = 0; i < n; i++) run(); final t = watch.elapsedMicroseconds * 1000 / n; if (t < best) best = t; }
  print('$name ${best.toStringAsFixed(2)}');
}
void main(List<String> a) {
  measure('k', () { sink += k(); });
  measure('k toDouble toInt', () { sink += (k() * 0.1 * 100).toInt(); });
  measure('sin toInt', () { sink += (sin(k() * 0.1) * 100).toInt(); });
  measure('sin sum', () { dsink += sin(k() * 0.1); });
  measure('sin only', () { dsink = sin(k() * 0.1); });
  measure('exp only', () { dsink = exp(k() * 0.1); });
  measure('log only', () { dsink = log(k() * 0.1 + 0.05); });
  measure('sin twice', () { dsink = sin(k() * 0.1) + sin(k() * 0.1); });
  if (sink == 42) print(dsink);
}
