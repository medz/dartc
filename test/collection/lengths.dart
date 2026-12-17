import 'links.dart' as links;

// The argument count is an external input. A 64 KiB grant holds fewer
// than 2733 nodes of either kind. Keep the first chain through the second.
void main(List<String> args) {
  final n = 2733 + args.length;
  final head = links.chain(n);
  print(links.sum(links.padded(n)));
  print(links.check(head, n));
}
