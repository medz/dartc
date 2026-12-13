final class Box(var int value);

int walk(int n, int acc) => n < 1 ? acc : walk(n - 1, acc + n);

int local(int n, bool first) {
  final total = walk(n, 0);
  final box = Box(total);
  box.value = box.value + 1;
  final fields = (total, box.value);
  if (first) return fields.$1;
  return fields.$2;
}

void main(List<String> args) {
  final n = 1000000 + args.length;
  print(local(n, true) + local(n, false));
}
