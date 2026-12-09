String shape(Object value) => switch (value) {
  (int left, int right) => '$left:$right',
  _ => 'other shape',
};

void main(List<String> args) {
  print(shape((args.length, -1)));
  print(shape((args.length, named: -1)));
}
