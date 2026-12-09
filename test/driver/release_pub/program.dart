import 'dart:ffi';

import 'package:dartc/interop.dart';

@Export<Int32 Function(Int32, Int32)>(symbol: 'staged_add')
int add(int a, int b) => a + b;

void main() {
  const builder = String.fromEnvironment('BUILDER');
  print('$builder: ${add(19, 23)}');
}
