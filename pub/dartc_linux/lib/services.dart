/// What the runtime asks of a system, for a program that links no C library
/// and so asks the Linux kernel.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_runtime/dartc_runtime.dart';

part 'src/services/clock.dart';
part 'src/services/kernel.dart';
part 'src/services/workers.dart';
