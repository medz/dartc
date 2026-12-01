class C<T> {}

typedef Alias<X, Y> = C<X>;
typedef Other<X, Y> = C<X>;

const make = Alias.new;
const specialized = make<int, String>;
const again = make<int, String>;
const other = Other.new;
const C<int> Function() inferred = Alias.new;
const C<int> Function() inferredLater = make;

void main() {
  print(specialized == C<int>.new); // expect: false
  print(identical(specialized, again)); // expect: true
  print(make == other); // expect: false
  print(specialized == (other<int, String>)); // expect: false
  print(specialized == (make<int, bool>)); // expect: false
  final generic = make;
  print(specialized == (generic<int, String>)); // expect: true
  print(inferred == C<int>.new); // expect: true
  print(inferredLater == C<int>.new); // expect: false
  print(specialized().runtimeType); // expect: C<int>
}
