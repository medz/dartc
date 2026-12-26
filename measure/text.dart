// Written by make.py.
import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

final class Thing(final int number);
final class Other(super.number) extends Thing;

var sink = 0;
final only = <String>[];

/// Nanoseconds for each of [units], the best of several samples.
void measure(String name, int units, void Function() run) {
  if (only.isNotEmpty && !only.every(name.contains)) return;
  var rounds = 1;
  final watch = Stopwatch();
  for (;;) {
    watch..reset()..start();
    for (var i = 0; i < rounds; i++) run();
    if (watch.elapsedMicroseconds > 1500 || rounds > 1 << 24) break;
    rounds *= 2;
  }
  var best = watch.elapsedMicroseconds;
  for (var sample = 0; sample < 6; sample++) {
    watch..reset()..start();
    for (var i = 0; i < rounds; i++) run();
    if (watch.elapsedMicroseconds < best) best = watch.elapsedMicroseconds;
  }
  print('$name ${(best * 1000 / (rounds * units)).toStringAsFixed(3)}');
}

var seed = 12345;
int next() => seed = (seed * 1103515245 + 12345) & 0x7fffffff;

var _k = 0;
int k() => _k = (_k * 5 + 7) & 63;

void texts(String kind, String part, int n) {
  final text = (part * (n ~/ part.length + 1)).substring(0, n), copy = String.fromCharCodes(text.codeUnits), half = text.substring(0, n >> 1);
  final words = [for (var i = 0; i < 64; i++) '${part.substring(0, 3)}${i * 37}'], padded = '  $text  ';
  final units = Uint16List.fromList(text.codeUnits), unitList = text.codeUnits.toList();
  final digits = RegExp(r'\d+x'), word = RegExp(r'\w+'), space = RegExp(r'\s+');
  measure('$kind $n concat two', 1, () { sink += (words[k()] + words[k()]).length; });
  measure('$kind $n concat three', 1, () { sink += ('(' + words[k()] + ')').length; });
  measure('$kind $n interpolate text', 1, () { sink += '${words[k()]}: ${words[k()]}'.length; });
  measure('$kind $n interpolate int', 1, () { sink += '${words[k()]} ${k()}'.length; });
  measure('$kind $n substring', 1, () { sink += text.substring(1, n - 1).length; });
  measure('$kind $n substring short', 1, () { final s = k() % n; sink += text.substring(s, s + 1).length; });
  measure('$kind $n index at', n, () { var s = 0; for (var i = 0; i < n; i++) if (text[i] == "e") s++; sink += s; });
  measure('$kind $n codeUnitAt', n, () { var s = 0; for (var i = 0; i < n; i++) s += text.codeUnitAt(i); sink += s; });
  measure('$kind $n codeUnits', n, () { var s = 0; for (final c in text.codeUnits) s += c; sink += s; });
  measure('$kind $n codeUnits toList', n, () { sink += text.codeUnits.toList().length; });
  measure('$kind $n runes', n, () { var s = 0; for (final c in text.runes) s += c; sink += s; });
  measure('$kind $n indexOf char', n, () { sink += text.indexOf("#"); });
  measure('$kind $n indexOf text', n, () { sink += text.indexOf("a#b"); });
  measure('$kind $n lastIndexOf', n, () { sink += text.lastIndexOf("#"); });
  measure('$kind $n contains not', n, () { if (text.contains("zq")) sink++; });
  measure('$kind $n split char', n, () { sink += text.split(" ").length; });
  measure('$kind $n split empty', n, () { sink += text.split("").length; });
  measure('$kind $n split text', n, () { sink += text.split(", ").length; });
  measure('$kind $n startsWith', 1, () { if (text.startsWith("abcd")) sink++; if (text.startsWith(half)) sink++; });
  measure('$kind $n endsWith', 1, () { if (text.endsWith("abcd")) sink++; if (text.endsWith(half)) sink++; });
  measure('$kind $n == same', n, () { if (text == copy) sink++; });
  measure('$kind $n == differ', 1, () { if (words[k()] == words[k()]) sink++; });
  measure('$kind $n compareTo', n, () { sink += text.compareTo(copy); });
  measure('$kind $n compareTo differ', 1, () { sink += words[k()].compareTo(words[k()]); });
  measure('$kind $n hashCode new', n, () { sink += (text + words[k()]).hashCode; });
  measure('$kind $n trim', n, () { sink += padded.trim().length; });
  measure('$kind $n toLowerCase', n, () { sink += text.toLowerCase().length; });
  measure('$kind $n toUpperCase', n, () { sink += text.toUpperCase().length; });
  measure('$kind $n replaceAll text', n, () { sink += text.replaceAll("e", "--").length; });
  measure('$kind $n replaceAll none', n, () { sink += text.replaceAll("#", "--").length; });
  measure('$kind $n replaceAllMapped', n, () { sink += text.replaceAllMapped("e", (m) => m[0]! + "x").length; });
  measure('$kind $n replaceFirst', n, () { sink += text.replaceFirst("e", "--").length; });
  measure('$kind $n replaceRange', n, () { sink += text.replaceRange(1, 2, "--").length; });
  measure('$kind $n padLeft', 1, () { sink += words[k()].padLeft(12).length; });
  measure('$kind $n repeat', n, () { sink += ("ab" * n).length; });
  measure('$kind $n fromCharCodes', n, () { sink += String.fromCharCodes(units).length; });
  measure('$kind $n fromCharCodes list', n, () { sink += String.fromCharCodes(unitList).length; });
  measure('$kind $n fromCharCode', 1, () { sink += String.fromCharCode(97 + k() % 26).length; });
  measure('$kind $n allMatches text', n, () { var s = 0; for (final m in "e".allMatches(text)) s += m.start; sink += s; });
  measure('$kind $n regexp hasMatch', n, () { if (digits.hasMatch(text)) sink++; });
  measure('$kind $n regexp allMatches', n, () { var s = 0; for (final m in word.allMatches(text)) s += m.end; sink += s; });
  measure('$kind $n regexp split', n, () { sink += text.split(space).length; });
  measure('$kind $n regexp replaceAll', n, () { sink += text.replaceAll(space, "-").length; });
  measure('$kind $n buffer write text', n, () { final b = StringBuffer(); for (var i = 0; i < n; i++) b.write(words[i & 63]); sink += b.toString().length; });
  measure('$kind $n buffer write int', n, () { final b = StringBuffer(); for (var i = 0; i < n; i++) b.write(i); sink += b.toString().length; });
  measure('$kind $n buffer writeCharCode', n, () { final b = StringBuffer(); for (var i = 0; i < n; i++) b.writeCharCode(97 + (i & 15)); sink += b.toString().length; });
  measure('$kind $n buffer writeln', n, () { final b = StringBuffer(); for (var i = 0; i < n; i++) b.writeln(words[i & 63]); sink += b.toString().length; });
  measure('$kind $n buffer writeAll', n, () { final b = StringBuffer()..writeAll(words, ", "); sink += b.toString().length * n; });
  measure('$kind $n += text', n, () { var s = ""; for (var i = 0; i < min(n, 500); i++) s += "x"; sink += s.length; });
}

void numbers() {
  final random = Random(5), base = Uri.parse("file:///home/a/pub/x/bin/y.dart");
  final words = [for (var i = 0; i < 64; i++) "w${i * 37}"], ten = [for (var i = 0; i < 10; i++) i * 3];
  final shorts = [for (var i = 0; i < 64; i++) "$i"], longs = [for (var i = 0; i < 64; i++) "${next()}"], hex = [for (var i = 0; i < 64; i++) next().toRadixString(16)];
  final fractions = [for (var i = 0; i < 64; i++) "${i * 0.25}"], longFractions = [for (var i = 0; i < 64; i++) "${next() / 7}"];
  final big = BigInt.from(3).pow(400), big2 = BigInt.from(7).pow(200), small = BigInt.from(1000003).pow(3), bigText = big.toString();
  measure('number int toString small', 1, () { sink += (k() % 100).toString().length; });
  measure('number int toString', 1, () { sink += (next()).toString().length; });
  measure('number int toString long', 1, () { sink += (next() * -next()).toString().length; });
  measure('number int toRadixString', 1, () { sink += next().toRadixString(16).length; });
  measure('number int.parse short', 1, () { sink += int.parse(shorts[k()]); });
  measure('number int.parse', 1, () { sink += int.parse(longs[k()]); });
  measure('number int.parse radix', 1, () { sink += int.parse(hex[k()], radix: 16); });
  measure('number int.tryParse bad', 1, () { if (int.tryParse(words[k()]) == null) sink++; });
  measure('number double toString short', 1, () { sink += (k() * 0.25).toString().length; });
  measure('number double toString long', 1, () { sink += (next() / 7).toString().length; });
  measure('number double toStringAsFixed', 1, () { sink += (next() / 7).toStringAsFixed(2).length; });
  measure('number double toStringAsPrecision', 1, () { sink += (next() / 7).toStringAsPrecision(5).length; });
  measure('number double toStringAsExponential', 1, () { sink += (next() / 7).toStringAsExponential(5).length; });
  measure('number double.parse short', 1, () { sink += double.parse(fractions[k()]).toInt(); });
  measure('number double.parse long', 1, () { sink += double.parse(longFractions[k()]).toInt(); });
  measure('number double.tryParse bad', 1, () { if (double.tryParse(words[k()]) == null) sink++; });
  measure('number num.parse', 1, () { sink += num.parse(shorts[k()]).toInt(); });
  measure('number double round', 1, () { sink += (next() * 0.37).round(); });
  measure('number int clamp', 1, () { sink += next().clamp(5, 500); });
  measure('number int gcd', 1, () { sink += next().gcd(360); });
  measure('number int pow', 1, () { sink += pow(3, k() & 15).toInt(); });
  measure('number int modPow', 1, () { sink += k().modPow(65537, 1000003); });
  measure('number sqrt', 1, () { sink += sqrt(next()).toInt(); });
  measure('number sin', 1, () { sink += (sin(k() * 0.1) * 100).toInt(); });
  measure('number exp log', 1, () { sink += (log(exp(k() * 0.1)) * 100).toInt(); });
  measure('number pow double', 1, () { sink += pow(k() * 0.1, 1.5).toInt(); });
  measure('number atan2', 1, () { sink += (atan2(k() * 0.1, 3) * 100).toInt(); });
  measure('number Random nextInt', 1, () { sink += random.nextInt(100); });
  measure('number Random nextDouble', 1, () { sink += (random.nextDouble() * 100).toInt(); });
  measure('number BigInt add', 1, () { sink += (big + big2).bitLength; });
  measure('number BigInt mul', 1, () { sink += (big * big2).bitLength; });
  measure('number BigInt div', 1, () { sink += (big ~/ small).bitLength; });
  measure('number BigInt toString', 1, () { sink += big.toString().length; });
  measure('number BigInt parse', 1, () { sink += BigInt.parse(bigText).bitLength; });
  measure('number DateTime parse', 1, () { sink += DateTime.parse("2024-05-06T07:08:09.123Z").day; });
  measure('number DateTime toString', 1, () { sink += DateTime.fromMillisecondsSinceEpoch(k() * 86400123, isUtc: true).toString().length; });
  measure('number DateTime utc parts', 1, () { sink += DateTime.utc(2000 + (k() & 15), 5, k() & 15).weekday; });
  measure('number Duration toString', 1, () { sink += Duration(milliseconds: next()).toString().length; });
  measure('number Uri parse', 1, () { sink += Uri.parse("https://example.com/a/b/c?x=1&y=2#z").path.length; });
  measure('number Uri resolve', 1, () { sink += base.resolve("../lib/${words[k()]}.dart").path.length; });
  measure('number Uri encodeComponent', 1, () { sink += Uri.encodeComponent("a b&c=${words[k()]}").length; });
  measure('number Object hash', 1, () { sink += Object.hash(k(), k(), 7) & 1; });
  measure('number Object hashAll', 1, () { sink += Object.hashAll(ten) & 1; });
}

void main(List<String> arguments) {
  only.addAll(arguments);
  for (final n in [8, 100, 5000]) texts('latin', 'name, other text value: ', n);
  for (final n in [8, 100, 5000]) texts('wide', '编译器 code, 性能 test value ', n);
  numbers();
  if (sink == 42) print(sink);
}
