/// Links PE images and writes import libraries.
library;

import 'dart:convert';
import 'dart:math' show max;
import 'dart:typed_data';

import 'package:dartc_aarch64/assembler.dart' show Arm64Assembler;
import 'package:dartc_aarch64/dartc_aarch64.dart'
    show arm64StubBytes, arm64Stubs;
import 'package:dartc_isa/dartc_isa.dart' show CodeLabel;
import 'package:dartc_linker/dartc_linker.dart';
import 'package:dartc_object/bytes.dart';
import 'package:dartc_object/coff.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart' show X64Assembler, X64Condition;

part 'src/exports.dart';
part 'src/functions.dart';
part 'src/helpers.dart';
part 'src/image.dart';
part 'src/imports.dart';
part 'src/loading.dart';
part 'src/places.dart';
part 'src/platform.dart';
part 'src/providers.dart';

/// Builds a console program that starts at [entry], which has no arguments
/// and never returns. With [namesFunctions], debuggers find the name of every
/// function.
ByteImage linkPe(
  NativeObject code,
  CoffMachine machine, {
  required String entry,
  bool namesFunctions = false,
  OverlayOutput? overlays,
  LinkedOutput? onLinked,
}) {
  final image = _PeImage(
    code.forEntry(entry),
    machine,
    entry: entry,
    namesFunctions: namesFunctions,
  );
  final file = image.build();
  overlays?.call(image.code, image.code.linkedOverlays(image._addresses));
  onLinked?.call((
    object: image.code,
    addresses: image._addresses,
    places: _Places.of(image),
  ));
  return file;
}

/// Builds a DLL that programs load as [name].
Uint8List linkPeLibrary(
  NativeObject code,
  CoffMachine machine, {
  required String name,
  bool namesFunctions = false,
}) {
  final finalizer = code.finalizer;
  return _PeImage(
    finalizer == null
        ? code
        : code
              .including([_loading(finalizer, machine)])
              .forEntry(_loadingSymbol),
    machine,
    entry: finalizer == null ? null : _loadingSymbol,
    library: name,
    namesFunctions: namesFunctions,
  ).build().bytes;
}
