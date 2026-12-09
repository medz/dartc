import 'dart:ffi';
import 'dart:math';

import 'package:dartc/interop.dart';

@Export<Double Function(Double)>()
double root(double x) => sqrt(x);
