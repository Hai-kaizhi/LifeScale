import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lifescale_mobile/app/app_shell.dart';
import 'package:lifescale_mobile/core/contract/model.dart';
import 'package:lifescale_mobile/core/theme/design_tokens.dart';
import 'package:lifescale_mobile/core/theme/theme_providers.dart';
import 'package:lifescale_mobile/features/plan/presentation/day_plan_controller.dart';
import 'package:lifescale_mobile/features/today/presentation/widgets/schedule_section.dart';

const _categoryLabels = {'work': '工作', 'study': '学习', 'life': '生活'};

String? _timeLabelOf(ScheduleItem item) {
  final mode = item.time['mode'];
  if (mode == 'range') {
    final end = item.time['endsAtDayBoundary'] == true || item.time['end'] == '00:00'
        ? '24:00'
        : item.time['end'] as String?;
    final start = item.time['start'] as String?;
    if (start == null) return null;
    return '$start - ${end ?? start}';
  }
  if (mode == 'point') return item.time['at'] as String?;
  return null;
}

/// 计划页「日」粒度面板（R-167）：未来日可新增/编辑/删除该日日程
/// （写入对应日期每日卡片，不可标记完成）；今天/过去只读并跳转各自入口。
class DayPlanPanel extends ConsumerStatefulWidget {
  const DayPlanPanel({super.key, required this.date});

  final DateTime date;

  @override
  ConsumerState<DayPlanPanel> createState() => _DayPlanPanelState();
}

class _DayPlanPanelState extends ConsumerState<DayPlanPanel> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncDate());
  }

  @override
  void didUpdateWidget(covariant DayPlanPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // postFrame 执行：didUpdateWidget 处于 build 期，直接改 provider 状态会触发
    // "markNeedsBuild called during build" 断言。
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncDate());
  }

  /// 计划页锚日变化 → 同步日面板目标日期（selectDate 对相同日期为空操作）。
  void _syncDate() {
    if (!mounted) return;
    ref.read(dayPlanControllerProvider.notifier).selectDate(widget.date);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(dayPlanControllerProvider);
    final controller = ref.read(dayPlanControllerProvider.notifier);
    final tokens = ref.watch(currentTokensProvider);
    final today = controller.todayKey();
    final dateKey = state.date;
    final isFuture = dateKey.compareTo(today) > 0;
    final isToday = dateKey == today;

    ref.listen<DayPlanState>(dayPlanControllerProvider, (previous, next) {
      final message = next.message;
      if (message != null && message.isNotEmpty && message != previous?.message) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(message)));
        Future.microtask(controller.clearTransient);
      }
      if (previous?.conflict == null && next.conflict != null) {
        _showConflictDialog(context, controller);
      }
    });

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                isFuture ? '这天安排' : '当天日程',
                style: const TextStyle(
                  fontSize: DesignTokens.fsH4,
                  fontWeight: FontWeight.w700,
                  color: DesignTokens.text,
                ),
              ),
              const Spacer(),
              if (isToday)
                TextButton(
                  onPressed: () =>
                      ref.read(appShellNavProvider.notifier).goToToday(dateKey),
                  child: const Text('去今日页编辑'),
                ),
              if (!isFuture && !isToday)
                // v0.6 R-168：历史入口并入今日页「日历」模式，过去日在该日回顾区编辑。
                TextButton(
                  onPressed: () =>
                      ref.read(appShellNavProvider.notifier).goToCalendar(dateKey),
                  child: const Text('去历史页编辑'),
                ),
            ],
          ),
          const SizedBox(height: 4),
          if (state.loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: Text('读取中…')),
            )
          else if (state.corrupted)
            Expanded(
              child: SingleChildScrollView(
                child: SelectableText(
                  state.corruptSource ?? '',
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: DesignTokens.fsSm,
                    height: 1.5,
                  ),
                ),
              ),
            )
          else ...[
            if ((state.record?.schedules ?? []).isEmpty)
              _EmptyDay(
                isFuture: isFuture,
                onAdd: () => _openEditor(context, controller, null),
              )
            else
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.only(bottom: 12),
                  itemCount: state.record!.schedules.length,
                  itemBuilder: (context, index) {
                    final item = state.record!.schedules[index];
                    return _DayScheduleRow(
                      item: item,
                      editable: isFuture,
                      saving: state.saving,
                      tokens: tokens,
                      onEdit: () => _openEditor(context, controller, item),
                      onDelete: () => _confirmDelete(context, controller, item),
                    );
                  },
                ),
              ),
            if (isFuture && (state.record?.schedules ?? []).isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _openEditor(context, controller, null),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('添加日程'),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Future<void> _openEditor(
    BuildContext context,
    DayPlanController controller,
    ScheduleItem? initial,
  ) {
    return showScheduleEditorSheet(
      context: context,
      initial: initial,
      onSave: (draft) async {
        if (initial == null) {
          await controller.addSchedule(draft);
        } else {
          await controller.updateSchedule(draft);
        }
      },
      onDelete: initial == null
          ? null
          : () async {
              await controller.deleteSchedule(initial.id);
            },
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    DayPlanController controller,
    ScheduleItem item,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除这条日程？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await controller.deleteSchedule(item.id);
    }
  }

  Future<void> _showConflictDialog(
    BuildContext context,
    DayPlanController controller,
  ) async {
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('该日卡片已在外部修改'),
        content: const Text('保存已暂停。你可以重新载入磁盘版本后重试，或以最新版本为基础覆盖。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'reload'),
            child: const Text('重新载入'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, 'overwrite'),
            child: const Text('覆盖磁盘版本'),
          ),
        ],
      ),
    );
    if (choice == 'reload') {
      await controller.reloadConflict();
    } else if (choice == 'overwrite') {
      await controller.overwriteDisk();
    }
  }
}

class _EmptyDay extends StatelessWidget {
  const _EmptyDay({required this.isFuture, required this.onAdd});

  final bool isFuture;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              isFuture ? '这一天还没有日程' : '当天没有日程记录',
              style: const TextStyle(color: DesignTokens.textMuted),
            ),
            if (isFuture) ...[
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('添加日程'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DayScheduleRow extends StatelessWidget {
  const _DayScheduleRow({
    required this.item,
    required this.editable,
    required this.saving,
    required this.tokens,
    required this.onEdit,
    required this.onDelete,
  });

  final ScheduleItem item;
  final bool editable;
  final bool saving;
  final dynamic tokens;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final time = _timeLabelOf(item);
    final isRecord = item.kind == 'record';
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: DesignTokens.surfaceWarm,
        borderRadius: BorderRadius.circular(DesignTokens.radiusControl),
        border: Border.all(color: DesignTokens.border),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 20,
            child: Text(
              isRecord ? '•' : '☐',
              style: const TextStyle(
                fontSize: 16,
                color: DesignTokens.textMuted,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              item.content,
              style: const TextStyle(
                fontSize: DesignTokens.fsBody,
                color: DesignTokens.text,
              ),
            ),
          ),
          if (time != null) ...[
            Text(
              time,
              style: const TextStyle(
                fontSize: DesignTokens.fsSm,
                color: DesignTokens.textMuted,
              ),
            ),
            const SizedBox(width: 6),
          ],
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: tokens.primary.withValues(alpha: .08),
              borderRadius: BorderRadius.circular(DesignTokens.radiusPill),
            ),
            child: Text(
              _categoryLabels[item.category] ?? item.category,
              style: const TextStyle(
                fontSize: DesignTokens.fsXxs,
                color: DesignTokens.textSecondary,
              ),
            ),
          ),
          if (editable) ...[
            IconButton(
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              onPressed: saving ? null : onEdit,
              icon: const Icon(Icons.edit_outlined,
                  size: 16, color: DesignTokens.textMuted),
            ),
            IconButton(
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              onPressed: saving ? null : onDelete,
              icon: const Icon(Icons.delete_outline,
                  size: 16, color: DesignTokens.textMuted),
            ),
          ],
        ],
      ),
    );
  }
}
