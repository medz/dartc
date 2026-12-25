// Nothing here allocates, so there is no collector to tell of a store.
var start = 0;

void main() {
  final list = <Object?>[];
  list.addAll(list);
  list.insertAll(start, list);
  for (var i = start; i < list.length; i++) {
    list[i] = main;
  }
  print(list.length);
}
