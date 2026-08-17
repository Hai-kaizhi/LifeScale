import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/features/sync/data/sync_model.dart';

void main() {
  group('VaultInfo.fromJson', () {
    test('解析仓库信息字段', () {
      final info = VaultInfo.fromJson({
        'vaultId': 'vlt_abc',
        'status': 'SYNCED',
        'cursor': 'base-1',
        'quotaUsed': 1024,
        'quotaLimit': 2147483648,
      });
      expect(info.vaultId, 'vlt_abc');
      expect(info.status, 'SYNCED');
      expect(info.cursor, 'base-1');
      expect(info.quotaUsed, 1024);
      expect(info.quotaLimit, 2147483648);
    });

    test('缺失字段使用默认值', () {
      final info = VaultInfo.fromJson({});
      expect(info.vaultId, '');
      expect(info.status, 'UNINITIALIZED');
      expect(info.quotaUsed, 0);
    });
  });

  test('SyncCloudStatus 分离账号云端状态与设备开关', () {
    final status = SyncCloudStatus.fromJson({
      'accountState': 'CLOUD_READY',
      'cloudInitialized': true,
      'currentDeviceEnabled': false,
      'enabledDeviceCount': 1,
      'vaultId': 'vlt_1',
      'vaultStatus': 'SYNCED',
      'quotaUsed': 1024,
      'quotaLimit': 2048,
    });
    expect(status.accountState, 'CLOUD_READY');
    expect(status.currentDeviceEnabled, isFalse);
    expect(status.enabledDeviceCount, 1);
    expect(status.quotaUsed, 1024);
  });

  group('AnalysisInfo.fromJson', () {
    test('解析归并统计与冲突明细', () {
      final info = AnalysisInfo.fromJson({
        'summary': {
          'localCount': 3,
          'remoteCount': 2,
          'localOnly': 1,
          'remoteOnly': 1,
          'same': 1,
          'conflict': 1,
        },
        'conflicts': [
          {'path': 'notes/x.md', 'localHash': 'a', 'remoteHash': 'b', 'conflictType': 'CONTENT'},
        ],
        'suggestedPath': 'MERGE',
        'options': {'upload': true, 'restore': true, 'merge': true},
      });
      expect(info.summary.localCount, 3);
      expect(info.summary.conflict, 1);
      expect(info.conflicts.length, 1);
      expect(info.conflicts.first.path, 'notes/x.md');
      expect(info.suggestedPath, 'MERGE');
      expect(info.options.merge, isTrue);
    });

    test('空冲突列表默认为空', () {
      final info = AnalysisInfo.fromJson({
        'summary': {},
        'suggestedPath': 'UPLOAD',
        'options': {},
      });
      expect(info.conflicts, isEmpty);
      expect(info.options.upload, isFalse);
    });
  });
}
