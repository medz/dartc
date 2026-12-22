import 'dart:ffi';

import 'package:dartc/interop.dart';

final class Fault(final int code) {}

int check(int n) => switchOn(n) + 1;

int switchOn(int n) {
  if (n < 0) throw n;
  if (n == 0) throw Fault(40);
  return n;
}

/// C cannot receive an exception, so each one ends here.
@Export<Int64 Function(Int64)>(symbol: 'settled')
int settled(int n) {
  var result = 0;
  try {
    result = check(n);
  } on int catch (e) {
    result = e * 2;
  } on Fault catch (e) {
    result = e.code + 2;
  } catch (_) {
    result = 1;
  } finally {
    result += 100;
  }
  return result;
}
