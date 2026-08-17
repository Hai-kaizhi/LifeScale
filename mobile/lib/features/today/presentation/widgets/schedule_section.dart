import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/contract/model.dart';
import '../../../../core/theme/design_tokens.dart';
import '../../../../core/theme/tone_theme_extension.dart';
import '../../../../core/theme/tone_tokens.dart';
import '../../domain/today_state.dart';
import '../../presentation/today_controller.dart';
import 'today_widgets.dart';

/// 今日日程段（四段固定顺序中的「今日日程」）。
///
/// 重点（isFocus=true）项**不独立成段**，而是在日程列表里用主色淡背景 +
/// 左侧主色竖条 + 主色时间/标题醒目标记（对齐老项目设计）。
/// 文件格式上「## 今日重点」段仍由契约层读写，跨端一致。
class ScheduleSection extends ConsumerWidget {
  const ScheduleSection({super.key, required this.state});

  final TodayState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = ToneThemeExtension.of(context);
    final controller = ref.read(todayControllerProvider.notifier);

    return GlassPanel(
      tokens: tokens,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ScheduleHeader(tokens: tokens, state: state),
          const SizedBox(height: 6),
          if (state.sortedSchedules.isEmpty)
            InlineEmpty(tokens: tokens, text: '今天还没有日程\n点底部「+」开始记录')
          else
            for (final item in state.sortedSchedules)
              _ScheduleRow(
                tokens: tokens,
                item: item,
                busy:
                    state.activeOperationId == item.id &&
                    state.opType != TodayOpType.none,
                onToggle: () => controller.toggleTask(item.id),
                onTap: () => showScheduleEditorSheet(
                  context: context,
                  initial: item,
                  onSave: (draft) =>
                      controller.updateSchedule(draft.copyWith(id: item.id)),
                  onDelete: () => controller.deleteSchedule(item.id),
                ),
              ),
        ],
      ),
    );
  }
}

class _ScheduleHeader extends StatelessWidget {
  const _ScheduleHeader({required this.tokens, required this.state});

  final ToneTokens tokens;
  final TodayState state;

  @override
  Widget build(BuildContext context) {
    // 完成度统计只计 task（R112-5）。
    final done = state.completedTaskCount;
    final total = state.taskCount;
    final focusCount = state.focusItems.length;
    return Row(
      children: [
        Expanded(
          child: Text(
            '今日日程',
            style: TextStyle(
              color: tokens.text,
              fontSize: 17,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        if (focusCount > 0) ...[
          Icon(Icons.star_rounded, color: tokens.primary, size: 15),
          const SizedBox(width: 2),
          Text(
            '$focusCount',
            style: TextStyle(
              color: tokens.primary,
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(width: 10),
        ],
        Text(
          total == 0 ? '暂无任务' : '任务 $done / $total',
          style: TextStyle(
            color: tokens.muted,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _ScheduleRow extends StatelessWidget {
  const _ScheduleRow({
    required this.tokens,
    required this.item,
    required this.busy,
    required this.onToggle,
    required this.onTap,
  });

  final ToneTokens tokens;
  final ScheduleItem item;
  final bool busy;
  final VoidCallback onToggle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isFocus = item.isFocus;
    final isTask = item.kind == 'task';
    final completed = item.completed && isTask;
    final accent = categoryColor(item.category);
    final timeLabel = _timeLabel(item);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          // 重点：主色淡背景 + 左侧主色竖条（醒目标记，替代独立重点段）。
          decoration: BoxDecoration(
            color: isFocus ? tokens.primary.withValues(alpha: 0.10) : null,
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // 重点项左侧主色竖条（非重点透明占位，保持对齐）。
              Container(
                width: 3,
                height: 42,
                margin: const EdgeInsets.only(right: 8),
                decoration: BoxDecoration(
                  color: isFocus ? tokens.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              _CheckCircle(
                tokens: tokens,
                completed: completed,
                isTask: isTask,
                busy: busy,
                onTap: onToggle,
              ),
              const SizedBox(width: 10),
              // 标题（上）+ 时间（下）两行布局。
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.content,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        // 重点 + 未完成：标题主色高亮；完成则统一 muted + 删除线。
                        color: completed
                            ? tokens.muted
                            : (isFocus ? tokens.primary : tokens.text),
                        fontSize: DesignTokens.fsBody,
                        fontWeight: isFocus ? FontWeight.w800 : FontWeight.w700,
                        decoration: completed
                            ? TextDecoration.lineThrough
                            : null,
                        height: 1.3,
                      ),
                    ),
                    if (timeLabel != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        timeLabel,
                        style: TextStyle(
                          color: tokens.muted,
                          fontSize: DesignTokens.fsXs,
                          fontWeight: FontWeight.w600,
                          height: 1.2,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              // 右侧：重点星标 + 性质标签（同一行，垂直居中对齐标题）。
              if (isFocus)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Icon(
                    Icons.star_rounded,
                    color: tokens.primary,
                    size: 16,
                  ),
                ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(DesignTokens.radiusPill),
                ),
                child: Text(
                  categoryLabel(item.category),
                  style: TextStyle(
                    color: accent,
                    fontSize: DesignTokens.fsXxs,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String? _timeLabel(ScheduleItem s) {
    final mode = s.time['mode'];
    if (mode == 'range') {
      final start = s.time['start'] as String? ?? '';
      // end 为 00:00（endsAtDayBoundary）时显示为 24:00，更直观。
      var end = s.time['end'] as String? ?? '';
      if (end == '00:00') end = '24:00';
      if (start.isEmpty) return null;
      return '$start - $end';
    }
    if (mode == 'point') return s.time['at'] as String?;
    return null;
  }
}

class _CheckCircle extends StatelessWidget {
  const _CheckCircle({
    required this.tokens,
    required this.completed,
    required this.isTask,
    required this.busy,
    required this.onTap,
  });

  final ToneTokens tokens;
  final bool completed;
  final bool isTask;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // 固定尺寸容器：勾选/未勾选/busy 三态共用同一外框尺寸，
    // 避免 radio_button_unlined ↔ check_circle 字形宽度差异导致整行左右抖动。
    return SizedBox(
      width: 28,
      height: 28,
      child: busy
          ? CircularProgressIndicator(strokeWidth: 2, color: tokens.primary)
          : InkWell(
              onTap: isTask ? onTap : null,
              borderRadius: BorderRadius.circular(14),
              child: Icon(
                // 记录类型（record）无勾选框（R112-4）。
                !isTask
                    ? Icons.history_edu_outlined
                    : (completed
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked),
                size: 22,
                color: completed ? tokens.primary : tokens.muted,
              ),
            ),
    );
  }
}

// ── 日程编辑 Sheet（公开入口，由今日页新建入口或点击行调用）──

/// 打开日程编辑 Sheet。
///
/// [initial] 为 null 表示新增；非 null 表示编辑已有项（[onDelete] 提供删除入口）。
/// [onSave] 收到草稿（id 为空串表示新增）；调用方决定 addSchedule / updateSchedule。
Future<void> showScheduleEditorSheet({
  required BuildContext context,
  required ScheduleItem? initial,
  required Future<void> Function(ScheduleItem draft) onSave,
  Future<void> Function()? onDelete,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    showDragHandle: true,
    builder: (_) => _ScheduleEditorSheet(
      initial: initial,
      onSave: onSave,
      onDelete: onDelete,
    ),
  );
}

class _ScheduleEditorSheet extends StatefulWidget {
  const _ScheduleEditorSheet({
    required this.initial,
    required this.onSave,
    required this.onDelete,
  });

  final ScheduleItem? initial;
  final Future<void> Function(ScheduleItem draft) onSave;
  final Future<void> Function()? onDelete;

  @override
  State<_ScheduleEditorSheet> createState() => _ScheduleEditorSheetState();
}

class _ScheduleEditorSheetState extends State<_ScheduleEditorSheet> {
  late final TextEditingController _title;
  late final TextEditingController _start;
  late final TextEditingController _end;
  late String _category;
  late String _kind;
  late bool _focus;

  @override
  void initState() {
    super.initState();
    final s = widget.initial;
    _title = TextEditingController(text: s?.content ?? '');
    final time = s?.time;
    final mode = time?['mode'];
    _start = TextEditingController(
      text: _extractTime(time, mode == 'range' ? 'start' : 'at') ?? '09:00',
    );
    _end = TextEditingController(
      text: mode == 'range' ? (_extractTime(time, 'end') ?? '10:00') : '10:00',
    );
    _category = s?.category ?? 'work';
    _kind = s?.kind ?? 'task';
    _focus = s?.isFocus ?? false;
  }

  @override
  void dispose() {
    _title.dispose();
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  String? _extractTime(Map<String, dynamic>? time, String key) {
    final v = time?[key];
    return v is String ? v : null;
  }

  bool _validTime(String v) =>
      RegExp(r'^\d{2}:\d{2}$').hasMatch(v) &&
      int.parse(v.substring(0, 2)) <= 23 &&
      int.parse(v.substring(3)) <= 59;

  Future<void> _submit() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请输入日程标题')));
      return;
    }
    if (!_validTime(_start.text) || !_validTime(_end.text)) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('时间格式应为 HH:MM')));
      return;
    }
    if (_start.text.compareTo(_end.text) >= 0) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('结束时间需要晚于开始时间')));
      return;
    }
    final time = <String, dynamic>{
      'mode': 'range',
      'start': _start.text,
      'end': _end.text,
      'endsAtDayBoundary': _end.text == '00:00',
    };
    final draft = ScheduleItem(
      // 新建时生成唯一 id（编辑时复用原 id）。
      // 之前新建 id 为空串 ''，导致 toggleTask('') 匹配所有空 id 任务、全部翻转。
      id:
          widget.initial?.id ??
          'local-${DateTime.now().microsecondsSinceEpoch}',
      content: title,
      time: time,
      category: _category,
      kind: _kind,
      completed: widget.initial?.completed ?? false,
      isFocus: _focus,
    );
    final navigator = Navigator.of(context);
    // try/finally 确保 onSave 抛异常时 Sheet 也一定关闭，不会卡住。
    try {
      await widget.onSave(draft);
    } finally {
      if (mounted) navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = ToneThemeExtension.of(context);
    final editing = widget.initial != null;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        8,
        20,
        MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.add_task_outlined, color: tokens.primary, size: 22),
              const SizedBox(width: 8),
              Text(
                editing ? '编辑日程' : '新增日程',
                style: TextStyle(
                  color: tokens.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _title,
            autofocus: !editing,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.subject_outlined),
              labelText: '日程标题',
              border: const OutlineInputBorder(),
              focusedBorder: OutlineInputBorder(
                borderSide: BorderSide(color: tokens.primary, width: 1.4),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _start,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.schedule_outlined, size: 20),
                    labelText: '开始',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _end,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.flag_outlined, size: 20),
                    labelText: '结束',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _ChoiceGroup(
            tokens: tokens,
            label: '性质',
            options: const [
              ('work', '工作', Icons.work_outline, Color(0xFF3B82F6)),
              ('study', '学习', Icons.menu_book_outlined, Color(0xFF8B5CF6)),
              ('life', '生活', Icons.eco_outlined, Color(0xFF22C55E)),
            ],
            value: _category,
            onChanged: (v) => setState(() => _category = v),
          ),
          const SizedBox(height: 10),
          _ChoiceGroup(
            tokens: tokens,
            label: '类型',
            options: const [
              ('task', '任务', Icons.check_circle_outline, null),
              ('record', '记录', Icons.history_edu_outlined, null),
            ],
            value: _kind,
            onChanged: (v) => setState(() => _kind = v),
          ),
          if (editing) ...[
            const SizedBox(height: 10),
            InkWell(
              onTap: () => setState(() => _focus = !_focus),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  vertical: 10,
                  horizontal: 12,
                ),
                decoration: BoxDecoration(
                  color: (_focus ? tokens.primary : tokens.muted).withValues(
                    alpha: 0.08,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      _focus ? Icons.star : Icons.star_border,
                      color: _focus ? tokens.primary : tokens.muted,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '标记为今日重点',
                        style: TextStyle(
                          color: tokens.text,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Switch(
                      value: _focus,
                      activeColor: tokens.primary,
                      onChanged: (v) => setState(() => _focus = v),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              if (editing)
                TextButton.icon(
                  onPressed: () async {
                    final navigator = Navigator.of(context);
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('删除日程'),
                        content: Text('确定删除「${widget.initial?.content}」吗？'),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text('取消'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text('删除'),
                          ),
                        ],
                      ),
                    );
                    if (ok == true) {
                      await widget.onDelete?.call();
                      if (mounted) navigator.pop();
                    }
                  },
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('删除'),
                  style: TextButton.styleFrom(foregroundColor: tokens.error),
                ),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text('取消', style: TextStyle(color: tokens.muted)),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _submit,
                icon: const Icon(Icons.check, size: 18),
                label: Text(editing ? '保存' : '新增'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 分段选择器（性质 / 类型）。
class _ChoiceGroup extends StatelessWidget {
  const _ChoiceGroup({
    required this.tokens,
    required this.label,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final ToneTokens tokens;
  final String label;
  final List<(String, String, IconData, Color?)> options;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: tokens.muted,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (final opt in options)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _ChoiceCard(
                    tokens: tokens,
                    option: opt,
                    selected: opt.$1 == value,
                    onTap: () => onChanged(opt.$1),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard({
    required this.tokens,
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final ToneTokens tokens;
  final (String, String, IconData, Color?) option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = option.$4 ?? tokens.primary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: selected
              ? color.withValues(alpha: 0.16)
              : tokens.primary.withValues(alpha: 0.045),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? color.withValues(alpha: 0.58)
                : tokens.primary.withValues(alpha: 0.12),
            width: 1.4,
          ),
        ),
        child: Column(
          children: [
            Icon(option.$3, color: color, size: 20),
            const SizedBox(height: 4),
            Text(
              option.$2,
              style: TextStyle(
                color: tokens.text,
                fontSize: 13,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
