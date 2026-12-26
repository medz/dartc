void main(List<String> args) {
  final n = int.parse(args[0]);
  final use = args[1] == 'use';
  var total = 0;
  for (var i = 0; i < n; i++) {
    final a = RegExp('[^a-z0-9 _-]'), b = RegExp(r'^>?\s*'), c = RegExp(r'^#+$');
    if (use) {
      total += 'Hello, World! 42'.replaceAll(a, '').length;
      total += '> quoted line'.replaceFirst(b, '').length;
      if (c.hasMatch('###')) total++;
    } else {
      total += a.pattern.length + b.pattern.length + c.pattern.length;
    }
  }
  print(total);
}
