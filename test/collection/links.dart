// Both field orders exceed one growth unit. The caller here supplies
// bounded lengths. The caller in lengths.dart supplies an external count.
final class Link(final Link? next, final int value);

final class Wide(final int value, final Wide? next, final int extra);

Link? chain(int n) => n == 0 ? null : Link(chain(n - 1), n);

Wide? padded(int n) => n == 0 ? null : Wide(n, padded(n - 1), 7);

int check(Link? link, int i) => link == null
    ? i
    : link.value == i
    ? check(link.next, i - 1)
    : -1;

int sum(Wide? link) =>
    link == null ? 0 : link.value + link.extra + sum(link.next);

/// Every call passes the link on, and only the last one makes objects of it.
Link topped(int depth, Link link) {
  if (depth > 0) return Link(topped(depth - 1, link), depth);
  return link.value.isEven ? Link(link, -1) : Link(Link(link, 1), -2);
}

int total(Link? link) => link == null ? 0 : link.value + total(link.next);

void main() {
  print(check(chain(0), 0));
  print(check(chain(2733), 2733));
  print(sum(padded(2049)));
  var values = 0;
  for (var i = 0; i < 1000; i++) {
    values += total(topped(3, Link(null, i)));
  }
  print(values);
}
