/// What `dart:ffi` lacks for programs that look after memory themselves. This is
/// an experiment: a later version may change it.
///
/// The types of memory are those of `dart:ffi`: [Pointer], [Struct], [Union] and
/// [Array]. Nothing checks them, as in C. To use memory that was given back or
/// never was the program's can end the process or change other values, and no
/// `catch` gets hold of that.
library;

import 'dart:ffi';

import 'package:dartc_libraries/primitives.dart' as machine;
import 'package:dartc_libraries/system/pages.dart' as system;

part 'memory/allocators.dart';
part 'memory/atomics.dart';
part 'memory/pages.dart';
part 'memory/places.dart';
part 'memory/slices.dart';
part 'memory/volatile.dart';

/// Has the compiler make sure that a function does without the heap where it does
/// not fail: neither it nor what it calls makes or uses an object, reads or
/// writes a variable, or calls what only a run tells. An error says which call
/// leads to what is wrong.
///
/// A path that has to throw is not looked at. So `a % b` and [memory] are fine,
/// and throw as they do elsewhere.
///
/// Only numbers, booleans, a [Pointer] and records of these can go in and out,
/// and so can extension types of these, such as [Slice] and [Arena]. A struct,
/// union or array of `dart:ffi` is used where it is, as `pointer.ref.field`, and
/// the function takes a `Pointer` to it. Functions of C have to be leaves. A
/// method needs a type that is no class, as an extension type is.
///
/// An isolate that is killed meanwhile ends only once the function returns. The
/// same goes for what it calls, whoever else calls that too.
///
/// ```dart
/// @heapless
/// int sum(Slice<Int64> numbers) {
///   var sum = 0;
///   for (var i = 0; i < numbers.length; i++) {
///     sum += numbers[i];
///   }
///   return sum;
/// }
/// ```
///
/// On `main` it says so of the whole program, which then has no runtime: no
/// collector, and nothing that catches or unwinds. An error that it throws ends
/// the process with the exit status 1 and says which function failed. Where the
/// stack is used up, the system ends the process, and nothing says why.
///
/// Another compiler than dartc checks none of this. Nor does dartc in a function
/// that the program never uses.
const heapless = _Heapless();

final class const _Heapless();

/// As [sizeOf], whose argument the analyzer wants to be a constant type.
// ignore: non_constant_type_argument
int _widthOf<T extends SizedNativeType>() => sizeOf<T>();
