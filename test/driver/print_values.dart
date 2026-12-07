import 'dart:core';
import 'dart:core' as core;

void print(int v) => core.print(v + 11);
void observe(Object? value) => core.print(value);
void main(List<String> argv) {
  print(argv.length);
  final n = argv.length;
  observe('$n');
  observe(0x7fffffffffffffff);
  observe(-9223372036854775808);
  observe('树\u0000🌲');
  observe('');
  observe(null);
  observe(n < 1);
}
