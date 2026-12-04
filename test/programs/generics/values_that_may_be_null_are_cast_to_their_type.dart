// What may be null is cast to its type without null, or to a type parameter
// that may or may not allow null.
class Box<T> {
  T? value;
  Box(this.value);
  T get unwrapped => value as T;
}

T unwrap<T>(T? value) => value as T;

void main() {
  print(Box<int>(1).unwrapped); // expect: 1
  print(Box<int?>(null).unwrapped); // expect: null
  print(unwrap<String?>(null)); // expect: null
  print(unwrap<String>('a')); // expect: a
  try {
    Box<int>(null).unwrapped;
  } on TypeError {
    print('not an int');
  }
  // expect: not an int
  try {
    unwrap<String>(null);
  } on TypeError {
    print('not a String');
  }
  // expect: not a String
  int? missing;
  try {
    print(missing as int);
  } on TypeError {
    print('not an int either');
  }
  // expect: not an int either
}
