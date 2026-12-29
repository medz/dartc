import 'dart:ffi';
import 'dart:math';

import 'package:dartc/interop.dart';

import '../support/no_collector.dart'
    if (dart.library.dartc.collector) 'dart:dartc.collector';

/// This library has no heap that a collection could free.
@Export<Void Function()>(symbol: 'collectNothing')
void collectNothing() => collectNext();

@Export<Double Function(Double)>(symbol: 'sine')
double sine(double x) => sin(x);

@Export<Double Function(Double)>(symbol: 'cosine')
double cosine(double x) => cos(x);

@Export<Double Function(Double)>(symbol: 'tangent')
double tangent(double x) => tan(x);

@Export<Double Function(Double)>(symbol: 'arcSine')
double arcSine(double x) => asin(x);

@Export<Double Function(Double)>(symbol: 'arcCosine')
double arcCosine(double x) => acos(x);

@Export<Double Function(Double)>(symbol: 'arcTangent')
double arcTangent(double x) => atan(x);

@Export<Double Function(Double, Double)>(symbol: 'angle')
double angle(double x, double y) => atan2(x, y);

@Export<Double Function(Double)>(symbol: 'exponential')
double exponential(double x) => exp(x);

@Export<Double Function(Double)>(symbol: 'logarithm')
double logarithm(double x) => log(x);

@Export<Double Function(Double, Double)>(symbol: 'power')
double power(double x, double y) => pow(x, y) as double;

@Export<Double Function(Double, Double)>(symbol: 'residue')
double residue(double x, double y) => x.remainder(y);

@Export<Double Function(Double, Double)>(symbol: 'modulo')
double modulo(double x, double y) => x % y;

@Export<Double Function(Int64)>(symbol: 'signedInterval')
double signedInterval(int x) => ((x & 255) - 126).remainder(3.5);

@Export<Double Function(Int64)>(symbol: 'wrappedInterval')
double wrappedInterval(int x) => ((x & 255) - 126) % 3.5;

@Export<Double Function(Double)>(symbol: 'root')
double root(double x) => sqrt(x);
