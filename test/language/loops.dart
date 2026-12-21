final class Link(final int value, final Link? next);
Link? chain(int n) {
  Link? head;
  var i = n;
  while (i > 0) {
    head = Link(i--, head);
  }
  return head;
}

int sum(Link? l) {
  var s = 0;
  while (l != null) {
    s += l.value;
    l = l.next;
  }
  return s;
}

int both(Link? l) {
  var s = 0;
  for (var a = l; a != null; a = a.next) {
    if (a.value == 3) continue;
    if (a.value > 7) break;
    s += a.value;
  }
  return s;
}

int first(Link l, int v) {
  for (Link? a = l; ; a = a.next) {
    if (a == null) return -1;
    if (a.value >= v) return a.value;
  }
}

int digits(int n) {
  var c = 0;
  do {
    c++;
    n = n ~/ 10;
    if (c == 30) break;
  } while (n > 0);
  return c;
}

int ever(int n) {
  while (true) {
    if (n > 100) return n;
    n = n * 2 + 1;
  }
}

int plain(int n) {
  var i = 0;
  for (; i < n; i += 2) {}
  for (i++; i < 20;) {
    i = i * 2;
  }
  return i;
}

int nest(int n) {
  var c = 0;
  for (var i = 0; i < n; i++) {
    var j = i;
    while (true) {
      if (j < 3) break;
      j -= 3;
      c++;
    }
    if (c > 50) break;
  }
  return c;
}

void main(List<String> args) {
  final l = chain(10 + args.length);
  print(sum(l));
  print(both(l));
  print(first(l!, 5));
  print(first(l, 500));
  print(digits(12345));
  print(digits(0));
  print(ever(args.length));
  print(plain(args.length + 5));
  print(nest(30));
}
