import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/contract/model.dart';
import '../../../../core/theme/design_tokens.dart';
import '../../../../core/theme/tone_theme_extension.dart';
import '../../../../core/theme/tone_tokens.dart';
import '../../domain/today_state.dart';
import '../../presentation/today_controller.dart';
import 'today_widgets.dart';

/// 快速记录段（先创建的在上方，按创建时间正序）。
///
/// 新增入口由今日页头的“新建今日内容”提供；行点击可编辑，长按/右侧按钮删除。
/// 创建时间在会话内显示（`HH:MM`）；契约不写时间戳，重载后无时间则仅按列表顺序展示。
class QuickNotesSection extends ConsumerWidget {
  const QuickNotesSection({super.key, required this.state});

  final TodayState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = ToneThemeExtension.of(context);
    final controller = ref.read(todayControllerProvider.notifier);
    // 先创建的在上面（正序）。
    final notes = state.draft?.quickNotes.toList() ?? const <QuickNote>[];

    return GlassPanel(
      tokens: tokens,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PanelTitle(tokens: tokens, title: '快速记录'),
          const SizedBox(height: 6),
          if (notes.isEmpty)
            InlineEmpty(tokens: tokens, text: '今天还没有快速记录')
          else
            for (final note in notes)
              _QuickNoteRow(
                tokens: tokens,
                note: note,
                onTap: () async {
                  // 行点击：打开编辑 Sheet（预填内容）。
                  await showQuickNoteSheet(
                    context: context,
                    tokens: tokens,
                    initial: note.content,
                    title: '编辑记录',
                    submitLabel: '保存',
                    onSubmit: (content) => controller.updateQuickNote(
                      QuickNote(
                        id: note.id,
                        content: content,
                        createdAt: note.createdAt,
                      ),
                    ),
                  );
                },
                onDelete: () async {
                  // 删除前确认弹窗：无标题、内容居中、取消/删除一左一右。
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      content: const Text(
                        '确定删除这条快速记录吗？',
                        textAlign: TextAlign.center,
                      ),
                      contentPadding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
                      actions: [
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: const Text('取消'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: DesignTokens.error,
                                ),
                                onPressed: () => Navigator.pop(ctx, true),
                                child: const Text('删除'),
                              ),
                            ),
                          ],
                        ),
                      ],
                      actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                    ),
                  );
                  if (ok == true) {
                    await controller.deleteQuickNote(note.id);
                  }
                },
              ),
        ],
      ),
    );
  }
}

class _QuickNoteRow extends StatelessWidget {
  const _QuickNoteRow({
    required this.tokens,
    required this.note,
    required this.onTap,
    required this.onDelete,
  });

  final ToneTokens tokens;
  final QuickNote note;

  /// 行点击：打开编辑 Sheet。
  final VoidCallback onTap;

  /// 删除（右侧按钮）。
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    // 创建时间：会话内从 createdAt（ISO）取 HH:MM；重载后 createdAt 为 HH:MM 形态。
    final timeLabel = _hhmmOf(note.createdAt);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            CircleAvatar(
              radius: 14,
              backgroundColor: tokens.primary.withValues(alpha: 0.12),
              child: Icon(Icons.edit_note, color: tokens.primary, size: 18),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    note.content,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: tokens.text,
                      fontSize: DesignTokens.fsBody,
                    ),
                  ),
                  if (timeLabel != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      timeLabel,
                      style: TextStyle(
                        color: tokens.muted,
                        fontSize: DesignTokens.fsXxs,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            IconButton(
              onPressed: onDelete,
              icon: Icon(Icons.close, size: 16, color: tokens.muted),
              tooltip: '删除',
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      ),
    );
  }

  /// 取快记的展示时间 `HH:MM`。
  ///
  /// createdAt 在两种形态间变化：
  /// - 新建/编辑时会话内为完整 ISO（如 `2026-08-05T15:25:00Z`）；
  /// - 从文件重载时，解析端把 `(HH:MM)` 后缀原样存入，故为纯 `HH:MM`。
  /// 两种都兼容：ISO→解析取时分；已是 `HH:MM`→直接返回。
  String? _hhmmOf(String? createdAt) {
    if (createdAt == null || createdAt.isEmpty) return null;
    // 已是 HH:MM 形态（文件重载）。
    if (RegExp(r'^\d{2}:\d{2}$').hasMatch(createdAt)) return createdAt;
    // ISO 形态（会话内）。
    final dt = DateTime.tryParse(createdAt);
    if (dt == null) return null;
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }
}

// ── 快记 Sheet（公开入口，新增/编辑通用；由今日页新建入口或行点击调用）──

/// 打开快记 Sheet（[initial] 非空为编辑态，否则为新增态）。
Future<void> showQuickNoteSheet({
  required BuildContext context,
  required ToneTokens tokens,
  required Future<void> Function(String content) onSubmit,
  String initial = '',
  String title = '快速记录',
  String submitLabel = '保存记录',
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: DesignTokens.surface,
    showDragHandle: true,
    builder: (ctx) => _QuickNoteSheet(
      tokens: tokens,
      onSubmit: onSubmit,
      initial: initial,
      title: title,
      submitLabel: submitLabel,
    ),
  );
}

/// 兼容旧调用（仅新增）。新代码请用 [showQuickNoteSheet]。
Future<void> showQuickNoteCreateSheet(
  BuildContext context,
  ToneTokens tokens,
  Future<void> Function(String content) onSubmit,
) {
  return showQuickNoteSheet(
    context: context,
    tokens: tokens,
    onSubmit: onSubmit,
  );
}

class _QuickNoteSheet extends StatefulWidget {
  const _QuickNoteSheet({
    required this.tokens,
    required this.onSubmit,
    required this.initial,
    required this.title,
    required this.submitLabel,
  });

  final ToneTokens tokens;
  final Future<void> Function(String content) onSubmit;
  final String initial;
  final String title;
  final String submitLabel;

  @override
  State<_QuickNoteSheet> createState() => _QuickNoteSheetState();
}

class _QuickNoteSheetState extends State<_QuickNoteSheet> {
  late final TextEditingController _controller;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final content = _controller.text.trim();
    if (content.isEmpty || _submitting) return;
    setState(() => _submitting = true);
    final navigator = Navigator.of(context);
    await widget.onSubmit(content);
    if (mounted) {
      setState(() => _submitting = false);
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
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
              CircleAvatar(
                radius: 18,
                backgroundColor: tokens.primary.withValues(alpha: 0.12),
                child: Icon(Icons.edit_note, color: tokens.primary, size: 22),
              ),
              const SizedBox(width: 10),
              Text(
                widget.title,
                style: TextStyle(
                  color: tokens.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            decoration: BoxDecoration(
              color: DesignTokens.surfaceWarm,
              borderRadius: BorderRadius.circular(DesignTokens.radiusCard),
              border: Border.all(color: DesignTokens.border),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: TextField(
              controller: _controller,
              autofocus: true,
              minLines: 4,
              maxLines: 8,
              maxLength: 500,
              textInputAction: TextInputAction.newline,
              decoration: const InputDecoration(
                border: InputBorder.none,
                hintText: '写下刚刚发生的事、想法或待办',
                counterText: '',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 48,
            child: FilledButton.icon(
              onPressed: _controller.text.trim().isEmpty || _submitting
                  ? null
                  : _submit,
              icon: _submitting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check, size: 18),
              label: Text(_submitting ? '保存中' : widget.submitLabel),
            ),
          ),
        ],
      ),
    );
  }
}
