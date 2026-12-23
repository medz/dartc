// What a loop writes to a field is there for whoever reads it next: a call on
// a rare path, code behind the loop, and what catches an object thrown in it.

class Meter {
  int count = 0, sum = 0;
  double scale = 1;

  void add(int n) {
    count = count + 1;
    sum = sum + n;
    if (n < 0) fail();
  }

  Never fail() => throw StateError('$count values, $sum in all');
}

String seen(Meter meter) => '${meter.count}/${meter.sum}/${meter.scale}';

void fill(Meter meter, List<int> values) {
  for (final n in values) {
    meter.add(n);
  }
}

/// The two can be one object.
int cross(Meter a, Meter b, int n) {
  var read = 0;
  for (var i = 0; i < n; i++) {
    a.count += 1;
    read += b.count;
  }
  return read;
}

void nested(Meter meter, int n) {
  for (var i = 0; i < n; i++) {
    for (var k = 0; k < i; k++) {
      meter.count++;
      meter.scale *= 2;
    }
    meter.sum += i;
  }
}

int until(Meter meter, int limit) {
  while (true) {
    meter.sum += 3;
    if (meter.sum > limit) break;
    meter.count++;
  }
  return meter.sum - meter.count;
}

String caught(Meter meter, List<int> values) {
  final log = <String>[];
  for (final n in values) {
    try {
      meter.add(n);
    } on StateError catch (e) {
      log.add('${e.message} ${seen(meter)}');
      meter.count = 0;
    }
  }
  return log.join('; ');
}

/// Growing reads the length that the loop has reached.
List<int> pushed(int n) {
  final list = <int>[];
  for (var i = 0; i < n; i++) {
    list.add(i);
    if (i % 3 == 2) list.removeLast();
  }
  return list;
}

void main(List<String> arguments) {
  final n = 5 + arguments.length;
  final meter = Meter();
  fill(meter, List.generate(n, (i) => i));
  print(seen(meter));
  try {
    fill(meter, [n, -1, 7]);
  } on StateError catch (e) {
    print('${e.message} ${seen(meter)}');
  }
  print('${cross(meter, meter, n)} ${cross(meter, Meter(), n)}');
  nested(meter, n);
  print(seen(meter));
  print('${until(meter, 40)} ${seen(meter)}');
  print(caught(meter, [1, -2, 3, 4, -5]));
  print(seen(meter));
  final list = pushed(4 * n);
  print('${list.length} $list');
}
