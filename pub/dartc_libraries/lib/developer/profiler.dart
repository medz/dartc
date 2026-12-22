part of 'developer.dart';

/// A name for what the program does at the moment.
@pragma('vm:isolate-unsendable')
abstract final class UserTag {
  static const maxUserTags = 64;

  /// The one tag with this label.
  factory(String label) => _tags[label] ??= _tags.length < maxUserTags
      ? _UserTag(label)
      : throw UnsupportedError('A program has at most $maxUserTags user tags');

  String get label;
  UserTag makeCurrent();
  static UserTag get defaultTag => _defaultTag;
}

final class _UserTag(@override final String label) implements UserTag {
  @override
  UserTag makeCurrent() {
    final before = _currentTag;
    _currentTag = this;
    return before;
  }
}

final _defaultTag = _UserTag('Default');
final _tags = <String, UserTag>{'Default': _defaultTag};
UserTag _currentTag = _defaultTag;

UserTag getCurrentTag() => _currentTag;
