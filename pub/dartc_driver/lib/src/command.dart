part of '../dartc_driver.dart';

/// The result of trying to build an executable entirely with SSA.
sealed class SsaCommandResult();

final class SsaCommandImage(final CommandImage image) extends SsaCommandResult;

final class SsaCommandFallback(
  final String reason, [
  final ({String path, int line, int column})? position,
]) extends SsaCommandResult;
