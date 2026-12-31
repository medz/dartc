class Of<T> {}

class Numbers extends Of<int> {}

mixin Pair<A, B extends String> on Of<A> {
  Type get types => (List<(A, B)>);
}

mixin Near<A, B extends A> on Of<A> {
  Type get types => (List<(A, B)>);
}

mixin Far<A, B extends List<A>> on Of<A> {
  Type get types => (List<(A, B)>);
}

mixin Taking<A, B extends void Function(A)> on Of<A> {
  Type get types => (List<(A, B)>);
}

class One extends Numbers with Pair {}

class Two extends Numbers with Near {}

class Three = Numbers with Far;

class Four = Numbers with Taking;

void main() {
  print(One().types == List<(int, String)>);
  print(Two().types == List<(int, int)>);
  print(Three().types == List<(int, List<int>)>);
  print(Four().types == List<(int, void Function(int))>);
}
