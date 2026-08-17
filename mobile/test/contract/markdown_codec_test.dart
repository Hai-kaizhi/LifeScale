import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/contract/markdown_codec.dart';
import 'package:lifescale_mobile/core/contract/model.dart';

/// 跨端契约测试：markdown_codec.dart（1:1 对齐桌面端 markdown.rs 测试集）。
///
/// 对应需求：R-108（AC-D6-1-1 跨端一致 / AC-D6-1-4 未知扩展保留）。
void main() {
  ScheduleItem sampleSchedule() => ScheduleItem(
    id: 'schedule-1',
    content: '写设计',
    time: {
      'mode': 'range',
      'start': '09:00',
      'end': '10:00',
      'endsAtDayBoundary': false,
    },
    category: 'work',
    kind: 'task',
    completed: false,
    isFocus: true,
  );

  DailyRecord sampleRecord() => DailyRecord(
    id: 'record-1',
    vaultId: 'vault',
    date: '2026-07-29',
    schedules: [sampleSchedule()],
    quickNotes: [
      QuickNote(
        id: 'note-1',
        content: '一条快记',
        createdAt: '2026-07-29T10:00:00+08:00',
      ),
    ],
    review: ReviewProgress(content: '完成', completed: true),
    status: RecordStatus.formalized,
    revision: 3,
    artifactPath: '我的记录/每日卡片/2026/07/2026-07-29.md',
    projectionStatus: ProjectionStatus.clean,
    unmanagedMarkdown: '## 我的附注\n\n不会被投影覆盖。',
  );

  group('render 干净格式（R104-1）', () {
    test('无 frontmatter / 无 HTML 注释 / 无时间戳后缀', () {
      final source = renderDailyCard(sampleRecord());
      expect(source.startsWith('---\n'), isFalse, reason: '不得以 frontmatter 开头');
      expect(
        source.contains('lifescale:'),
        isFalse,
        reason: '不得含 lifescale 标记: $source',
      );
      expect(source.contains('<!--'), isFalse, reason: '不得含 HTML 注释: $source');
      expect(
        source.contains('2026-07-29T10:00:00'),
        isFalse,
        reason: '不得含快记时间戳: $source',
      );
    });

    test('使用中文类别标签（R104-2）', () {
      final source = renderDailyCard(sampleRecord());
      expect(
        source.contains('- [ ] [工作] 写设计'),
        isTrue,
        reason: 'focus/task 行: $source',
      );
    });

    test('自由区用水平线分隔（R104-4）', () {
      final source = renderDailyCard(sampleRecord());
      expect(
        source.contains('\n---\n## 我的附注'),
        isTrue,
        reason: '水平线后自由区: $source',
      );
      expect(source.contains('unmanaged:start'), isFalse);
      expect(source.contains('unmanaged:end'), isFalse);
    });
  });

  group('render task/record（R-103 + R104-2）', () {
    test('record 无复选前缀：- [生活] content', () {
      final item = ScheduleItem(
        id: 's1',
        content: '记得取快递',
        time: {'mode': 'unscheduled'},
        category: 'life',
        kind: 'record',
        completed: false,
        isFocus: false,
      );
      final r = DailyRecord(
        id: 'r',
        vaultId: 'v',
        date: '2026-08-03',
        schedules: [item],
        quickNotes: [],
        review: ReviewProgress.empty,
        status: RecordStatus.draft,
        revision: 0,
        artifactPath: 'p',
        projectionStatus: ProjectionStatus.clean,
      );
      expect(renderDailyCard(r).contains('- [生活] 记得取快递'), isTrue);
    });

    test('task 有复选前缀：- [ ] [工作] content', () {
      final item = ScheduleItem(
        id: 's1',
        content: '写周报',
        time: {'mode': 'unscheduled'},
        category: 'work',
        kind: 'task',
        completed: false,
        isFocus: false,
      );
      final r = DailyRecord(
        id: 'r',
        vaultId: 'v',
        date: '2026-08-03',
        schedules: [item],
        quickNotes: [],
        review: ReviewProgress.empty,
        status: RecordStatus.draft,
        revision: 0,
        artifactPath: 'p',
        projectionStatus: ProjectionStatus.clean,
      );
      expect(renderDailyCard(r).contains('- [ ] [工作] 写周报'), isTrue);
    });
  });

  group('clean roundtrip（R104-6）', () {
    test('render→parse 业务内容完整保留', () {
      final record = sampleRecord();
      final source = renderDailyCard(record);
      final parsed = parseDailyCard(
        vaultId: 'vault',
        date: record.date,
        path: record.artifactPath,
        source: source,
        fallbackId: 'record-1',
      );
      expect(parsed.isError, isFalse);
      final p = parsed.record!;
      expect(p.id, 'record-1');
      expect(p.date, record.date);
      expect(p.schedules.length, 1);
      expect(p.schedules[0].content, '写设计');
      expect(p.schedules[0].category, 'work');
      expect(p.schedules[0].kind, 'task');
      expect(p.schedules[0].completed, isFalse);
      expect(p.schedules[0].isFocus, isTrue);
      expect(p.quickNotes.length, 1);
      expect(p.quickNotes[0].content, '一条快记');
      expect(p.review.content, '完成');
      expect(p.unmanagedMarkdown, record.unmanagedMarkdown);
    });
  });

  group('legacy 格式兼容（R104-5）', () {
    const legacy =
        '---\n'
        'lifescale_schema: 3\n'
        'lifescale_record_id: legacy-record-9\n'
        'lifescale_revision: 7\n'
        '---\n\n'
        '## 今日重点\n'
        '- [ ] 写设计\n\n'
        '## 今日日程\n'
        '<!-- lifescale:schedule:legacy-sched-1 -->\n'
        '- [ ] [work] 写设计 @ 09:00 - 10:00\n\n'
        '## 快速记录\n'
        '<!-- lifescale:quick-note:legacy-note-1 -->\n'
        '- 一条快记 (2026-07-29T10:00:00+08:00)\n\n'
        '## 今日复盘\n'
        '完成\n\n'
        '<!-- lifescale:unmanaged:start -->\n'
        '## 我的附注\n\n'
        '不会被投影覆盖。\n'
        '<!-- lifescale:unmanaged:end -->\n';

    test('旧版 frontmatter id/revision 恢复', () {
      final parsed = parseDailyCard(
        vaultId: 'vault',
        date: '2026-07-29',
        path: '我的记录/每日卡片/2026/07/2026-07-29.md',
        source: legacy,
      );
      expect(parsed.isError, isFalse);
      final p = parsed.record!;
      expect(p.id, 'legacy-record-9');
      expect(p.revision, 7);
      expect(p.schedules.length, 1);
      expect(p.schedules[0].id, 'legacy-sched-1');
      expect(p.schedules[0].category, 'work');
      expect(p.quickNotes.length, 1);
      expect(p.quickNotes[0].id, 'legacy-note-1');
      expect(p.quickNotes[0].createdAt, '2026-07-29T10:00:00+08:00');
      expect(p.review.content, '完成');
      expect(p.unmanagedMarkdown, '## 我的附注\n\n不会被投影覆盖。');
    });

    test('R104-10：旧版 parse→render 输出干净', () {
      final parsed = parseDailyCard(
        vaultId: 'vault',
        date: '2026-07-29',
        path: '我的记录/每日卡片/2026/07/2026-07-29.md',
        source: legacy,
      ).record!;
      final reprojected = renderDailyCard(parsed);
      expect(reprojected.startsWith('---\n'), isFalse);
      expect(reprojected.contains('lifescale:'), isFalse);
      expect(reprojected.contains('<!--'), isFalse);
      expect(reprojected.contains('2026-07-29T10:00:00'), isFalse);
      expect(reprojected.contains('- [ ] [工作] 写设计'), isTrue);
      expect(reprojected.contains('- 一条快记'), isTrue);
    });
  });

  group('双语类别解析（R104-8）', () {
    test('中文与旧英文都映射到存储 category', () {
      // 通过 render+parse 间接验证（直接解析 schedule 段需私有 API，此处用 roundtrip）。
      final record = DailyRecord(
        id: 'r',
        vaultId: 'v',
        date: '2026-08-03',
        schedules: [
          ScheduleItem(
            id: 'a',
            content: 't1',
            time: {'mode': 'unscheduled'},
            category: 'work',
            kind: 'task',
            completed: false,
            isFocus: false,
          ),
          ScheduleItem(
            id: 'b',
            content: 't2',
            time: {'mode': 'unscheduled'},
            category: 'study',
            kind: 'task',
            completed: false,
            isFocus: false,
          ),
          ScheduleItem(
            id: 'c',
            content: 't3',
            time: {'mode': 'unscheduled'},
            category: 'life',
            kind: 'record',
            completed: false,
            isFocus: false,
          ),
        ],
        quickNotes: [],
        review: ReviewProgress.empty,
        status: RecordStatus.formalized,
        revision: 0,
        artifactPath: '我的记录/每日卡片/2026/08/2026-08-03.md',
        projectionStatus: ProjectionStatus.clean,
      );
      final source = renderDailyCard(record);
      final parsed = parseDailyCard(
        vaultId: 'v',
        date: '2026-08-03',
        path: record.artifactPath,
        source: source,
      ).record!;
      expect(parsed.schedules.map((s) => s.category).toList(), [
        'work',
        'study',
        'life',
      ]);
    });
  });

  group('确定性子 id（R104-7）', () {
    test('相同内容相同 id，重复项 occurrence 递增', () {
      const source =
          '# 2026-08-03\n\n## 今日重点\n\n## 今日日程\n'
          '- [ ] [工作] 重复任务\n- [ ] [工作] 重复任务\n\n'
          '## 快速记录\n- 同一条\n- 同一条\n\n## 今日复盘\n完成\n';
      final first = parseDailyCard(
        vaultId: 'vault',
        date: '2026-08-03',
        path: '我的记录/每日卡片/2026/08/2026-08-03.md',
        source: source,
      ).record!;
      final second = parseDailyCard(
        vaultId: 'vault',
        date: '2026-08-03',
        path: '我的记录/每日卡片/2026/08/2026-08-03.md',
        source: source,
      ).record!;
      expect(first.id, second.id);
      expect(
        first.schedules.map((s) => s.id).toList(),
        second.schedules.map((s) => s.id).toList(),
      );
      expect(first.schedules[0].id, isNot(first.schedules[1].id));
      expect(
        first.quickNotes.map((n) => n.id).toList(),
        second.quickNotes.map((n) => n.id).toList(),
      );
      expect(first.quickNotes[0].id, isNot(first.quickNotes[1].id));
    });
  });

  group('R-106 校验链', () {
    test('R106-2 文件级：日期格式无效报错', () {
      final r = parseDailyCard(
        vaultId: 'v',
        date: 'not-a-date',
        path: 'x.md',
        source: '# 不重要\n',
      );
      expect(r.isError, isTrue);
      expect(r.error, contains('日期'));
    });

    test('R106-2 标题级：缺少必需标题报错', () {
      const source =
          '# 2026-08-03\n\n## 今日重点\n- [ ] 任务\n\n## 今日日程\n- [ ] [工作] 任务\n\n## 快速记录\n- 记录\n';
      final r = parseDailyCard(
        vaultId: 'v',
        date: '2026-08-03',
        path: 'daily/x.md',
        source: source,
      );
      expect(r.isError, isTrue);
      expect(r.error, contains('缺少必需标题'));
    });

    test('R106-2 顺序级：标题顺序异常报错', () {
      const source =
          '# 2026-08-03\n\n## 今日日程\n- [ ] [工作] 任务\n\n## 今日重点\n- [ ] 重点\n\n## 快速记录\n- 记录\n\n## 今日复盘\n复盘内容\n';
      final r = parseDailyCard(
        vaultId: 'v',
        date: '2026-08-03',
        path: 'daily/x.md',
        source: source,
      );
      expect(r.isError, isTrue);
      expect(r.error, contains('顺序异常'));
    });

    test('R106-2 一致性级：标题日期与文件名不一致报错', () {
      const source =
          '# 2026-08-01\n\n## 今日重点\n- [ ] 任务\n\n## 今日日程\n- [ ] [工作] 任务\n\n## 快速记录\n- 记录\n\n## 今日复盘\n复盘\n';
      final r = parseDailyCard(
        vaultId: 'v',
        date: '2026-08-03',
        path: 'daily/2026-08-03.md',
        source: source,
      );
      expect(r.isError, isTrue);
      expect(r.error, contains('不一致'));
    });

    test('R106-3：错误信息含文件路径', () {
      final r = parseDailyCard(
        vaultId: 'v',
        date: '2026-08-03',
        path: '我的记录/每日卡片/2026/08/2026-08-03.md',
        source: '# 损坏\n',
      );
      expect(r.isError, isTrue);
      expect(r.error, contains('我的记录/每日卡片/2026/08/2026-08-03.md'));
    });

    test('R106-4：单文件失败不影响其他（调用方负责跳过，本测试验证返回 error 而非抛异常）', () {
      final r = parseDailyCard(
        vaultId: 'v',
        date: '2026-08-03',
        path: 'bad.md',
        source: '# 损坏\n',
      );
      expect(r.isError, isTrue);
      // 不抛异常即可让调用方跳过本文件继续其他文件。
    });
  });
}
