// The documentation lets a call without `const` find the values of the build.
bool get isDeclared => bool.hasEnvironment('not.declared');

void main() {
  print(isDeclared);
  print(bool.fromEnvironment('not.declared', defaultValue: true));
  print(new bool.fromEnvironment('not.declared', defaultValue: true));
  print(int.fromEnvironment('not.declared', defaultValue: 3) + 1);
  print(String.fromEnvironment('not.declared', defaultValue: 'other'));
}
