part of '../dartc_driver.dart';

/// The result of trying to build an executable entirely with SSA.
sealed class SsaCommandResult();

/// An executable of [bytes] that holds [functions] functions built here.
final class SsaCommandImage(final Uint8List bytes, final int functions)
    extends SsaCommandResult;

final class SsaCommandFallback(
  final String reason, [
  final ({String path, int line, int column})? position,
]) extends SsaCommandResult;
