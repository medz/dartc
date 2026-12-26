import 'package:collection/collection.dart';
import 'package:csv/csv.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

void main() {
  final rows = [
    ['name', 'when', 'amount', 'note'],
    for (var i = 0; i < 20000; i++)
      [
        'n$i',
        DateTime.utc(2020, 1, 1 + i % 400).toIso8601String(),
        i * 13.37,
        'a "quoted", text\n$i',
      ],
  ];
  final text = csv.encode(rows);
  print(text.length);
  final back = csv.decode(text);
  print(back.length);
  final money = NumberFormat.currency(locale: 'en_US', symbol: r'$');
  final day = DateFormat('EEEE, d MMMM yyyy', 'en_US');
  final groups = groupBy(
    back.skip(1),
    (row) => DateTime.parse('${row[1]}').month,
  );
  for (final month in groups.keys.sorted((a, b) => a - b)) {
    final sum = groups[month]!.map((row) => num.parse('${row[2]}')).sum;
    print(
      '$month ${money.format(sum)} ${day.format(DateTime.parse('${groups[month]!.first[1]}'))}',
    );
  }
  print(p.normalize(p.join('a', '..', 'b', './c', p.basename('/x/y.dart'))));
  print(Intl.plural(3, one: 'one', other: 'many', name: 'x', args: [3]));
}
