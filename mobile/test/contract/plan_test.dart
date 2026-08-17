import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/contract/plan.dart';

void main() {
  test('计划路径与跨周期推进', () {
    const week = PlanPeriod(kind: PlanKind.week, key: '2020-W53');
    expect(planPath(week), '计划/周/2020-W53.md');
    expect(shiftPlanPeriod(week, 1)!.key, '2021-W01');
    const month = PlanPeriod(kind: PlanKind.month, key: '2026-12');
    expect(shiftPlanPeriod(month, 1)!.key, '2027-01');
    expect(periodFromPlanPath('计划/周/2026-W99.md'), isNull);
  });

  test('语义提取忽略代码围栏并保留原文', () {
    const source =
        '## 健康\n- [ ] 跑步 3 次\n'
        '[年度](计划/年/2026.md#健康)\n'
        '```md\n## 假标题\n- [x] 假任务\n```\n'
        '### 睡眠\n- [X] 早睡\n';
    final parsed = parsePlan('计划/周/2026-W33.md', source)!;
    expect(parsed.headings, hasLength(2));
    expect(parsed.checkboxes, hasLength(2));
    expect(parsed.checkboxes.first.heading, '健康');
    expect(parsed.links, hasLength(1));
    expect(parsed.source, source);
  });

  test('复盘区块重复保存只更新最后一个标准区块', () {
    final first = upsertPlanReview('# 本周\n', PlanKind.week, '做得不错');
    final second = upsertPlanReview(first, PlanKind.week, '需要早睡');
    expect(RegExp('## 周复盘').allMatches(second), hasLength(1));
    expect(planReviewBody(second, PlanKind.week), '需要早睡');
    expect(second, isNot(contains('做得不错')));
  });
}
