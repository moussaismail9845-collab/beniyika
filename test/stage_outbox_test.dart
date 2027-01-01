import 'dart:async';

import 'package:beniyika/stage_outbox.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('two offline transitions survive reopen and preserve order within the verified wash', () async {
    final writes = <String>[];
    StageOutbox start(String who, String place, bool online) =>
        StageOutbox(who, place, () => true, (id, stage) async {
          if (!online) throw TimeoutException('offline');
          writes.add('$id:$stage');
          return 'ok';
        }, () {});
    final first = start('a', '1', false);
    await first.add('car', 'washing');
    await first.add('car', 'ready');
    await Future<void>.delayed(Duration.zero);
    expect(
      first.project({'id': 'car', 'status': 'waiting'})['status'],
      'ready',
    );
    expect(first.count, 2);
    first.dispose();
    for (final second in [start('a', '2', true), start('b', '1', true)]) {
      await second.sync();
      expect(second.count, 0);
      second.dispose();
    }
    expect(writes, isEmpty);
    final reopened = start('a', '1', true);
    await reopened.sync();
    await reopened.sync();
    expect(writes, ['car:washing', 'car:ready']);
    expect(reopened.count, 0);
    expect(reopened.add('car', 'delivered'), throwsStateError);
    reopened.dispose();
  });
  test(
    'account switch during a request preserves its key, conflict needs review',
    () async {
      bool current = true;
      final called = Completer<void>();
      final reply = Completer<String>();
      final one = StageOutbox('a', '1', () => current, (id, target) {
        called.complete();
        return reply.future;
      }, () {});
      await one.add('car', 'washing');
      await called.future;
      current = false;
      reply.complete('ok');
      await Future<void>.delayed(Duration.zero);
      one.dispose();
      final two = StageOutbox(
        'a',
        '1',
        () => true,
        (id, target) async => 'conflict',
        () {},
      );
      await two.sync();
      expect(two.conflict, isTrue);
      expect(two.count, 0);
      expect(
        two.project({'id': 'car', 'status': 'cancelled'})['status'],
        'cancelled',
      );
      await two.acknowledgeConflicts();
      expect(two.conflict, isFalse);
      two.dispose();
    },
  );
}
