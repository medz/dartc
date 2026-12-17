void main(List<String> args) {
  for (var i = 3; i < 1614; i += 4) {
    display(args);
  }
}

void display(List<String> args) {
  print((int.parse(args.single) * 7 + 5) & 0xffffffff);
}
