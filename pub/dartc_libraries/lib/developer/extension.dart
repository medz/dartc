part of 'developer.dart';

/// What a service extension answers.
final class ServiceExtensionResponse {
  new result(String this.result) : errorCode = null, errorDetail = null;

  new error(int this.errorCode, String this.errorDetail) : result = null {
    if (errorCode != invalidParams &&
        (errorCode! < extensionErrorMin || errorCode! > extensionErrorMax)) {
      throw ArgumentError.value(errorCode, 'errorCode', 'Out of range');
    }
  }

  static const invalidParams = -32602;
  static const extensionError = -32000;
  static const extensionErrorMax = -32000;
  static const extensionErrorMin = -32016;

  final String? result;
  final int? errorCode;
  final String? errorDetail;

  bool isError() => errorCode != null;
}

typedef ServiceExtensionHandler = Future<ServiceExtensionResponse> Function(
  String method,
  Map<String, String> parameters,
);

final _extensions = <String>{};

/// Checks [method]. No client can call its [handler].
void registerExtension(String method, ServiceExtensionHandler handler) {
  if (!method.startsWith('ext.')) {
    throw ArgumentError.value(method, 'method', "Must begin with 'ext.'");
  }
  if (!_extensions.add(method)) {
    throw ArgumentError.value(method, 'method', 'Already registered');
  }
}

bool get extensionStreamHasListener => false;

/// Does nothing, as nobody listens.
void postEvent(
  String eventKind,
  Map eventData, {
  String stream = 'Extension',
}) {}
