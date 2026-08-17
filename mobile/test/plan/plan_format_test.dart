import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/contract/plan.dart';
import 'package:lifescale_mobile/features/plan/plan_format.dart';

PlanDocument _document(
  String path,
  PlanPeriod period,
  String source,
  List<PlanCheckbox> checkboxes,
) =>
    PlanDocument(
      period: period,
      path: path,
      source: source,
      headings: const [],
      checkboxes: checkboxes,
      links: const [],
    );

void main() {
  group('v0.5 planFormat', () {
    test('toggles a checked checkbox back to unchecked (1-based line, indented)', () {
      const source = '## 计划\n\n  - [x] 写方案\n- [ ] 复审\n';
      expect(
        toggleCheckboxLine(source, 3),
        '## 计划\n\n  - [ ] 写方案\n- [ ] 复审\n',
      );
    });

    test('toggles an unchecked checkbox to checked and keeps CRLF line endings', () {
      const source = '## 计划\r\n\r\n- [ ] 写方案\r\n';
      expect(
        toggleCheckboxLine(source, 3),
        '## 计划\r\n\r\n- [x] 写方案\r\n',
      );
    });

    test('returns null for out-of-range or non-checkbox lines', () {
      const source = '- [ ] 唯一项\n';
      expect(toggleCheckboxLine(source, 2), isNull);
      expect(toggleCheckboxLine(source, 0), isNull);
      expect(toggleCheckboxLine('纯文本行\n', 1), isNull);
    });

    test('removes a line and keeps the rest', () {
      const source = '- [ ] 一\n- [x] 二\n- [ ] 三\n';
      expect(removeLine(source, 2), '- [ ] 一\n- [ ] 三\n');
      expect(removeLine(source, 5), isNull);
    });

    test('replaces an item\'s text and kind while keeping the checked state', () {
      const source = '- [x] [任务] 旧内容\n';
      expect(
        replacePlanItem(source, 1, PlanItemKind.record, ' 新内容 '),
        '- [x] [记录] 新内容\n',
      );
      expect(replacePlanItem(source, 2, PlanItemKind.task, '越界'), isNull);
      expect(
        replacePlanItem('纯文本\n', 1, PlanItemKind.task, '不是复选框'),
        isNull,
      );
      // CRLF 行尾保留
      expect(
        replacePlanItem('- [ ] [任务] 旧\r\n', 1, PlanItemKind.task, '新'),
        '- [ ] [任务] 新\r\n',
      );
    });

    test('derives the day period and its label（R167-1）', () {
      expect(
        periodFor(PlanKind.day, DateTime(2026, 8, 15)).key,
        '2026-08-15',
      );
      expect(
        periodLabel(const PlanPeriod(kind: PlanKind.day, key: '2026-08-15')),
        '2026年8月15日 · 周六',
      );
    });

    test('derives ISO week identity across the calendar-year boundary', () {
      expect(
        periodFor(PlanKind.week, DateTime(2024, 12, 30)).key,
        '2025-W01',
      );
      expect(periodFor(PlanKind.month, DateTime(2026, 8, 12)).key, '2026-08');
      expect(periodFor(PlanKind.year, DateTime(2026, 8, 12)).key, '2026');
    });

    test('formats week ranges within and across months', () {
      expect(weekRangeLabel('2026-W33'), '8月10日–16日');
      expect(weekRangeLabel('2026-W36'), '8月31日–9月6日');
    });

    test('formats period labels for week, month and year', () {
      expect(
        periodLabel(const PlanPeriod(kind: PlanKind.week, key: '2026-W33')),
        '2026年第33周 · 8月10日–16日',
      );
      expect(
        periodLabel(const PlanPeriod(kind: PlanKind.month, key: '2026-08')),
        '2026年8月',
      );
      expect(
        periodLabel(const PlanPeriod(kind: PlanKind.year, key: '2026')),
        '2026年',
      );
    });

    test('creates a skeleton document with the 计划 section', () {
      expect(
        planDocumentTemplate(const PlanPeriod(kind: PlanKind.week, key: '2026-W33')),
        '# 2026-W33 本周计划\n\n## 计划\n',
      );
    });

    test('appends a plain item to an existing document', () {
      const source = '# 2026-W33 本周计划\n\n## 计划\n\n- [ ] 旧条目\n';
      expect(
        appendPlanItem(
          const PlanPeriod(kind: PlanKind.week, key: '2026-W33'),
          source,
          PlanItemKind.task,
          ' 新条目 ',
        ),
        '# 2026-W33 本周计划\n\n## 计划\n\n- [ ] 旧条目\n- [ ] [任务] 新条目\n',
      );
    });

    test('creates the skeleton when appending to an empty document', () {
      expect(
        appendPlanItem(
          const PlanPeriod(kind: PlanKind.month, key: '2026-08'),
          '',
          PlanItemKind.task,
          '完成月报',
        ),
        '# 2026-08 本月计划\n\n## 计划\n- [ ] [任务] 完成月报\n',
      );
    });

    test('parses checklist items with and without kind prefixes', () {
      final document = _document(
        '计划/周/2026-W33.md',
        const PlanPeriod(kind: PlanKind.week, key: '2026-W33'),
        '- [x] [任务] 完成需求分析\n- [ ] [记录] 整理了会议纪要\n- [ ] 没有前缀的条目',
        const [
          PlanCheckbox(
            checked: true,
            text: '[任务] 完成需求分析',
            lineNumber: 1,
            heading: null,
          ),
          PlanCheckbox(
            checked: false,
            text: '[记录] 整理了会议纪要',
            lineNumber: 2,
            heading: null,
          ),
          PlanCheckbox(
            checked: false,
            text: '没有前缀的条目',
            lineNumber: 3,
            heading: null,
          ),
        ],
      );

      final items = planChecklistItems(document);
      expect(items, hasLength(3));
      expect(items[0].lineNumber, 1);
      expect(items[0].checked, isTrue);
      expect(items[0].text, '完成需求分析');
      expect(items[0].kind, PlanItemKind.task);
      expect(items[1].text, '整理了会议纪要');
      expect(items[1].kind, PlanItemKind.record);
      expect(items[2].text, '没有前缀的条目');
      expect(items[2].kind, isNull);
    });

    test('hides empty-text items left by the legacy template', () {
      final document = _document(
        '计划/月/2026-08.md',
        const PlanPeriod(kind: PlanKind.month, key: '2026-08'),
        '## 目标\n\n- [ ] \n\n- [ ] 有效条目\n',
        const [
          PlanCheckbox(
            checked: false,
            text: '',
            lineNumber: 3,
            heading: null,
          ),
          PlanCheckbox(
            checked: false,
            text: '有效条目',
            lineNumber: 5,
            heading: null,
          ),
        ],
      );
      final items = planChecklistItems(document);
      expect(items, hasLength(1));
      expect(items.first.text, '有效条目');
    });

    test('reorders checkbox lines while keeping other lines in place', () {
      final source = [
        '# 2026-W33 本周计划',
        '',
        '## 计划',
        '',
        '- [x] 第一项',
        '- [ ] 第二项',
        '',
        '一段说明。',
        '',
        '- [ ] [记录] 第三项',
      ].join('\n');
      // 原复选框行号：5、6、10 → 新顺序：10、5、6（把第三项挪到最前）
      final next = reorderPlanItems(source, [10, 5, 6]);
      expect(
        next,
        [
          '# 2026-W33 本周计划',
          '',
          '## 计划',
          '',
          '- [ ] [记录] 第三项',
          '- [x] 第一项',
          '',
          '一段说明。',
          '',
          '- [ ] 第二项',
        ].join('\n'),
      );
    });

    test('rejects reorder input that is not the full checkbox set', () {
      const source = '- [x] 甲\n- [ ] 乙\n';
      expect(reorderPlanItems(source, [1]), isNull);
      expect(reorderPlanItems(source, [1, 1]), isNull);
      expect(reorderPlanItems(source, [1, 2, 3]), isNull);
      expect(reorderPlanItems(source, [1, 2]), '- [x] 甲\n- [ ] 乙\n');
    });

    test('calendar month window spans 13 months around the anchor', () {
      final window = calendarMonthWindow('2026-08');
      expect(window, hasLength(13));
      expect(window.first, '2026-02');
      expect(window.last, '2027-02');
      expect(window[6], '2026-08');
    });

    test('month cells start on Monday and include overflow days', () {
      final cells = monthCells('2026-08');
      expect(cells, hasLength(42));
      // 2026-08-01 是周六，所在周的周一是 2026-07-27。
      expect(cells.first, '2026-07-27');
      expect(cells[6], '2026-08-02');
      expect(monthLabel('2026-08'), '2026年8月');
    });
  });
}
