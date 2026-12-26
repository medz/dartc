import 'dart:isolate';

/// Variables whose first values each isolate makes for itself.
class Counts {
  int runs = 0;
  List<String> names = const [];
  void add(String name) {
    runs++;
    names = [...names, name];
  }
}

final counts = Counts();
final texts = <String, int>{};
var current = Counts();

String work(String name, int times) {
  final before = '${counts.runs}${texts.length}${current.runs}';
  for (var i = 0; i < times; i++) {
    counts.add('$name$i');
    texts['$name$i'] = i;
    current = Counts()..add(name);
  }
  return '$before ${counts.runs} ${counts.names.last} ${texts.length} '
      '${current.names}';
}

Future<void> main() async {
  print(work('main', 3));
  print(
    await Future.wait([
      for (final name in ['a', 'b', 'c'])
        Isolate.run(() => work(name, 20000 ~/ 100)),
    ]),
  );
  print(await Isolate.run(() => Isolate.run(() => work('inner', 2))));
  // What an isolate sends is a copy of its own.
  final sent = await Isolate.run(() {
    work('sent', 2);
    return counts;
  });
  sent.add('here');
  print('${sent.names} ${counts.names} ${identical(sent, counts)}');
}
