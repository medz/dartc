import 'other.dart' deferred as o;

void main() => print(o.G<int>); // error 22: Only a generic type, generic function, generic instance method, or generic constructor can have type arguments.
