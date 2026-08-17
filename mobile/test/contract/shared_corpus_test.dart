import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/contract/fingerprint.dart';
import 'package:lifescale_mobile/core/contract/markdown_codec.dart';
import 'package:lifescale_mobile/core/contract/plan.dart';

void main() {
  final corpus = Directory('../cross-end-corpus');

  test('R129 Android 使用单一共享语料并匹配 FNV/确定性 ID 快照', () async {
    final snapshot =
        jsonDecode(
              await File(
                '${corpus.path}/contract-snapshot.json',
              ).readAsString(),
            )
            as Map<String, dynamic>;
    final ids = <String>[
      derivedId(path: 'notes/test.md', kind: 'list-item', content: 'repeat'),
      derivedId(
        path: 'notes/test.md',
        kind: 'list-item',
        content: 'repeat',
        occurrence: 1,
      ),
    ];
    expect(ids, snapshot['derivedIds']);
    final unknown = await File(
      '${corpus.path}/unknown/future-format.xyz',
    ).readAsBytes();
    expect(fnv1a64Hex(unknown), snapshot['unknownFileHash']);
  });

  test('R129 未知 Markdown 扩展经过 Android 往返仍逐字保留', () async {
    final source = await File(
      '${corpus.path}/daily/unknown_extensions.md',
    ).readAsString();
    final parsed = parseDailyCard(
      vaultId: 'vault',
      date: '2026-08-04',
      path: '我的记录/每日卡片/2026/08/2026-08-04.md',
      source: source,
    );
    expect(parsed.error, isNull);
    final rendered = renderDailyCard(parsed.record!);
    expect(rendered, contains(':::custom-extension\n未知扩展必须逐字保留。\n:::'));
    expect(rendered, contains('print("## 今日重点")'));
    expect(rendered, contains('| GFM | 表格 |'));
  });

  test('R157 计划派生项与 Rust 共用同一黄金快照', () async {
    final snapshot =
        jsonDecode(
              await File(
                '${corpus.path}/contract-snapshot.json',
              ).readAsString(),
            )
            as Map<String, dynamic>;
    final source = await File(
      '${corpus.path}/plans/weekly-rich.md',
    ).readAsString();
    final parsed = parsePlan('计划/周/2026-W33.md', source)!;
    final value = parsed.toJson();
    final expected = snapshot['planProjection'] as Map<String, dynamic>;
    expect(value['period'], expected['period']);
    expect(value['path'], expected['path']);
    expect(value['headings'], expected['headings']);
    expect(value['checkboxes'], expected['checkboxes']);
    expect(value['links'], expected['links']);
  });
}
