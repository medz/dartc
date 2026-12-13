// Both field orders and widths cross a grant boundary. The live tail must
// survive a refill before the next link can be made.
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

void main() {
  print(check(chain(0), 0));
  print(check(chain(2733), 2733));
  print(sum(padded(2049)));
}
