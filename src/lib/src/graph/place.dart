/// A place in the source: the function that is there, its file and its line,
/// and the call that [outer] is at if its body replaced that call.
final class CallPlace(
  final String function,
  final String uri,
  final int line, [
  final CallPlace? outer,
]) {
  /// This place where its function replaced a call at [site].
  CallPlace within(CallPlace site) =>
      CallPlace(function, uri, line, outer?.within(site) ?? site);
}
