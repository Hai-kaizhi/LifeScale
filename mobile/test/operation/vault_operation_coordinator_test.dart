import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/operation/draft_flush_registry.dart';
import 'package:lifescale_mobile/core/operation/vault_operation_coordinator.dart';

void main() {
  test('一致快照先冲刷草稿，并把后续写入排队到复制完成之后', () async {
    final events = <String>[];
    final drafts = DraftFlushRegistry();
    drafts.register('editor', () async => events.add('flush'));
    final coordinator = VaultOperationCoordinator(drafts);
    final snapshotStarted = Completer<void>();
    final releaseSnapshot = Completer<void>();
    final snapshot = coordinator.runConsistentSnapshot(() async {
      events.add('snapshot-start');
      snapshotStarted.complete();
      await releaseSnapshot.future;
      events.add('snapshot-end');
    });
    await snapshotStarted.future;
    final write = coordinator.runWrite(() async => events.add('write'));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(events, ['flush', 'snapshot-start']);
    releaseSnapshot.complete();
    await Future.wait([snapshot, write]);
    expect(events, ['flush', 'snapshot-start', 'snapshot-end', 'write']);
  });
}
