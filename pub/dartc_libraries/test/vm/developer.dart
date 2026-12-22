import 'dart:developer';

import 'package:test/test.dart';

void main() {
  test('timeSync gives what its callback gives', () {
    expect(Timeline.timeSync('work', () => 1, flow: Flow.begin()), 1);
    expect(() => Timeline.timeSync('work', () => throw 'x'), throwsA('x'));
    final before = Timeline.now;
    expect(Timeline.now, greaterThanOrEqualTo(before));
  });

  test('a task is passed on only when its operations are finished', () {
    final task = TimelineTask()..start('work');
    expect(task.pass, throwsStateError);
    task.finish();
    expect(TimelineTask.withTaskId(task.pass()).pass(), task.pass());
  });

  test('a user tag is current until the next', () {
    final tag = UserTag('mine');
    expect(tag.makeCurrent().label, 'Default');
    expect(getCurrentTag(), same(tag));
    expect(UserTag.defaultTag.makeCurrent(), same(tag));
    expect(() {
      for (var i = 0; i <= UserTag.maxUserTags; i++) {
        UserTag('$i');
      }
    }, throwsUnsupportedError);
  });

  test('extensions are checked, and the service is not there', () async {
    Future<ServiceExtensionResponse> answer(String _, Map<String, String> _) =>
        throw UnimplementedError();
    expect(() => registerExtension('x.y', answer), throwsArgumentError);
    registerExtension('ext.x.y', answer);
    expect(() => registerExtension('ext.x.y', answer), throwsArgumentError);
    expect(() => ServiceExtensionResponse.error(1, ''), throwsArgumentError);
    expect(ServiceExtensionResponse.error(-32001, '').isError(), isTrue);
    expect(debugger(when: false), isFalse);
    final info = await Service.getInfo();
    expect((info.majorVersion, info.serverUri), (0, null));
  });
}
