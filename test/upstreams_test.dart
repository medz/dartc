/// Tests what tool/upstreams.dart writes and when.
library;

import 'dart:io';

import 'package:test/test.dart';

import '../tool/upstreams.dart';

const _old = (hash: '1111111111111111111111111111111111111111', date: 'a');
const _new = (hash: '2222222222222222222222222222222222222222', date: 'b');

String _body(String title, [({String hash, String date}) to = _new]) =>
    bodyOf(upstreams.first, (
      pinned: (hash: _old.hash, date: _old.date, title: ''),
      commits: [(hash: to.hash, date: to.date, title: title)],
      places: {'accepted/3.0': 2},
    ));

void main() {
  test('every checkout has an upstream', () {
    final modules = File('.gitmodules').readAsStringSync();
    final paths = RegExp(r'path = (\S+)').allMatches(modules);
    expect(
      {for (final path in paths) path[1]},
      {for (final upstream in upstreams) upstream.path},
    );
  });

  test('a title of a commit links nothing and notifies nobody', () {
    final body = _body('Fix `it` for @someone (#12)');
    expect(body, contains("`Fix 'it' for @someone (#12)`"));
    expect(body, contains('compare/${_old.hash}...${_new.hash}'));
  });

  test('an upstream has one open issue, which follows it', () {
    final body = _body('One');
    final open = (number: 7, body: body, open: true, declined: false);
    expect(stepFor(null, body), Step.open);
    expect(stepFor(open, body), Step.keep);
    expect(stepFor(open, _body('Two', _old)), Step.rewrite);
    expect(stepFor(open, null), Step.close);
    expect(stepFor(null, null), Step.keep);
  });

  test('a closed issue stays closed for what it told', () {
    final body = _body('One');
    final done = (number: 7, body: body, open: false, declined: false);
    final declined = (number: 7, body: body, open: false, declined: true);
    expect(stepFor(done, null), Step.keep);
    expect(stepFor(done, body), Step.open);
    expect(stepFor(declined, body), Step.keep);
    expect(stepFor(declined, _body('Two', _old)), Step.open);
  });
}
