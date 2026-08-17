import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lifescale_mobile/core/contract/plan.dart';
import 'package:lifescale_mobile/core/theme/design_tokens.dart';
import 'package:lifescale_mobile/features/calendar_review/data/review_service.dart';
import 'package:lifescale_mobile/features/plan/data/plan_repository.dart';
import 'package:lifescale_mobile/features/plan/plan_format.dart';
import 'package:lifescale_mobile/features/plan/presentation/plan_controller.dart';

/// 周视图工具区（R-163）：复盘与滚动到下周入口。
class WeekToolsBar extends ConsumerWidget {
  const WeekToolsBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(planControllerProvider);
    final controller = ref.read(planControllerProvider.notifier);
    if (state.file == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          TextButton(
            onPressed: () => showPlanReviewSheet(context, controller, state),
            child: const Text('复盘'),
          ),
          const SizedBox(width: 4),
          TextButton(
            onPressed: () => showPlanRolloverSheet(context, controller, state),
            child: const Text('滚动到下周'),
          ),
        ],
      ),
    );
  }
}

/// 复盘 bottom sheet（R-163）：周报（实际）与周计划（目标）对照 + 复盘写入计划文件。
Future<void> showPlanReviewSheet(
  BuildContext context,
  PlanController controller,
  PlanState state,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: DesignTokens.surface,
    builder: (sheetContext) => _ReviewSheet(controller: controller, state: state),
  );
}

class _ReviewSheet extends StatefulWidget {
  const _ReviewSheet({required this.controller, required this.state});

  final PlanController controller;
  final PlanState state;

  @override
  State<_ReviewSheet> createState() => _ReviewSheetState();
}

class _ReviewSheetState extends State<_ReviewSheet> {
  late final TextEditingController _textController = TextEditingController(
    text: widget.state.file == null
        ? ''
        : planReviewBody(widget.state.file!.document.source, PlanKind.week),
  );
  String? _report;
  bool _reportLoading = true;

  @override
  void initState() {
    super.initState();
    _loadReport();
  }

  Future<void> _loadReport() async {
    try {
      final parts = widget.state.period.key.split('-W');
      final report = await ReviewService()
          .generateWeeklyReport(int.parse(parts.first), int.parse(parts.last));
      if (mounted) setState(() => _report = report);
    } catch (_) {
      if (mounted) setState(() => _report = null);
    } finally {
      if (mounted) setState(() => _reportLoading = false);
    }
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  void _submit() {
    final body = _textController.text;
    if (body.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('复盘内容不能为空')),
      );
      return;
    }
    widget.controller.saveReview(body);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.state.file == null
        ? const <PlanChecklistItem>[]
        : planChecklistItems(widget.state.file!.document);
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '周复盘 · 实际与目标对照',
            style: TextStyle(
              fontSize: DesignTokens.fsH3,
              fontWeight: FontWeight.w800,
              color: DesignTokens.text,
            ),
          ),
          const SizedBox(height: 12),
          Container(
            height: 200,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: DesignTokens.bg,
              borderRadius: BorderRadius.circular(DesignTokens.radiusControl),
            ),
            child: _reportLoading
                ? const Center(child: Text('周报生成中…'))
                : _report == null
                    ? const Center(child: Text('本周还没有可生成的周报（暂无正式记录）。'))
                    : SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '周报 · 实际',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _report!,
                              style: const TextStyle(
                                fontSize: DesignTokens.fsSm,
                                height: 1.5,
                              ),
                            ),
                            const SizedBox(height: 10),
                            const Text(
                              '周计划 · 目标',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 6),
                            if (items.isEmpty)
                              const Text('本周计划暂无条目。')
                            else
                              for (final item in items)
                                Text(
                                  '${item.checked ? '☑' : '☐'} ${item.text}',
                                  style: TextStyle(
                                    fontSize: DesignTokens.fsSm,
                                    decoration: item.checked
                                        ? TextDecoration.lineThrough
                                        : null,
                                    color: item.checked
                                        ? DesignTokens.textMuted
                                        : DesignTokens.text,
                                  ),
                                ),
                          ],
                        ),
                      ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _textController,
            maxLines: 4,
            // ignore: prefer_const_constructors
            decoration: InputDecoration(
              hintText: '这一周过得怎么样？收获了什么，下周想怎么调整？',
              filled: true,
              fillColor: DesignTokens.bg,
              border: const OutlineInputBorder(
                borderRadius: BorderRadius.all(
                  Radius.circular(DesignTokens.radiusControl),
                ),
                borderSide: BorderSide(color: DesignTokens.border),
              ),
              enabledBorder: const OutlineInputBorder(
                borderRadius: BorderRadius.all(
                  Radius.circular(DesignTokens.radiusControl),
                ),
                borderSide: BorderSide(color: DesignTokens.border),
              ),
              focusedBorder: const OutlineInputBorder(
                borderRadius: BorderRadius.all(
                  Radius.circular(DesignTokens.radiusControl),
                ),
                borderSide: BorderSide(color: DesignTokens.primary, width: 1.4),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _submit,
                child: const Text('保存复盘'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 滚动两段式 bottom sheet（R-163）：勾选未完成项 → 预览 → 确认滚动。
Future<void> showPlanRolloverSheet(
  BuildContext context,
  PlanController controller,
  PlanState state,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: DesignTokens.surface,
    builder: (sheetContext) => _RolloverSheet(controller: controller, state: state),
  );
}

class _RolloverSheet extends StatefulWidget {
  const _RolloverSheet({required this.controller, required this.state});

  final PlanController controller;
  final PlanState state;

  @override
  State<_RolloverSheet> createState() => _RolloverSheetState();
}

class _RolloverSheetState extends State<_RolloverSheet> {
  final Set<int> _selected = {};
  PlanRolloverPreview? _preview;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final items = widget.state.file == null
        ? const <PlanChecklistItem>[]
        : planChecklistItems(widget.state.file!.document)
            .where((item) => !item.checked)
            .toList();
    _selected.addAll(items.map((item) => item.lineNumber));
  }

  Future<void> _runPreview() async {
    setState(() => _busy = true);
    final preview =
        await widget.controller.previewRollover(_selected.toList()..sort());
    if (!mounted) return;
    setState(() {
      _busy = false;
      _preview = preview;
    });
  }

  Future<void> _commit() async {
    setState(() => _busy = true);
    await widget.controller.rollover(_selected.toList()..sort());
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final unfinished = widget.state.file == null
        ? const <PlanChecklistItem>[]
        : planChecklistItems(widget.state.file!.document)
            .where((item) => !item.checked)
            .toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '滚动未完成项到下周',
            style: TextStyle(
              fontSize: DesignTokens.fsH3,
              fontWeight: FontWeight.w800,
              color: DesignTokens.text,
            ),
          ),
          const SizedBox(height: 10),
          if (unfinished.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: Text('本周全部完成，无可滚动项。')),
            )
          else if (_preview == null)
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  const Text('勾选要带到下周的未完成项：',
                      style: TextStyle(color: DesignTokens.textMuted)),
                  const SizedBox(height: 6),
                  for (final item in unfinished)
                    CheckboxListTile(
                      value: _selected.contains(item.lineNumber),
                      onChanged: (checked) {
                        setState(() {
                          if (checked == true) {
                            _selected.add(item.lineNumber);
                          } else {
                            _selected.remove(item.lineNumber);
                          }
                        });
                      },
                      title: Text(item.text),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                    ),
                ],
              ),
            )
          else ...[
            Text('将滚动到 ${_preview!.targetPeriod.key}'),
            const SizedBox(height: 6),
            if (_preview!.additions.isEmpty)
              const Text('没有需要滚动的新项目（所选条目均已存在）。')
            else
              for (final text in _preview!.additions)
                Text('＋ $text',
                    style: const TextStyle(fontSize: DesignTokens.fsSm)),
            if (_preview!.duplicates.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '下周计划已包含 ${_preview!.duplicates.length} 项相同条目，将跳过重复项。',
                  style: const TextStyle(color: DesignTokens.textMuted),
                ),
              ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              TextButton(
                onPressed: _busy
                    ? null
                    : () {
                        if (_preview == null) {
                          Navigator.of(context).pop();
                        } else {
                          setState(() => _preview = null);
                        }
                      },
                child: Text(_preview == null ? '取消' : '返回重选'),
              ),
              const Spacer(),
              FilledButton(
                onPressed: _busy || _selected.isEmpty
                    ? null
                    : () {
                        if (_preview == null) {
                          _runPreview();
                        } else {
                          _commit();
                        }
                      },
                child: Text(_preview == null ? '预览滚动' : '确认滚动'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
