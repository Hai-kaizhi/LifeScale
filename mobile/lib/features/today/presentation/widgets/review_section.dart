import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/tone_theme_extension.dart';
import '../../../../core/theme/tone_tokens.dart';
import '../../domain/today_state.dart';
import 'today_widgets.dart';

/// 今日复盘段（R112-8 单段自由长文本，空内容允许）。
///
/// 编辑入口由今日页头的“新建今日内容”提供，本段只展示。
class ReviewSection extends ConsumerWidget {
  const ReviewSection({super.key, required this.state});

  final TodayState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = ToneThemeExtension.of(context);
    final content = state.draft?.review.content ?? '';
    final hasContent = content.trim().isNotEmpty;

    return GlassPanel(
      tokens: tokens,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PanelTitle(tokens: tokens, title: '今日复盘'),
          const SizedBox(height: 8),
          if (!hasContent)
            InlineEmpty(tokens: tokens, text: '今天有什么收获？')
          else
            Text(
              content,
              style: TextStyle(color: tokens.text, fontSize: 14, height: 1.7),
            ),
        ],
      ),
    );
  }
}

// ── 复盘编辑 Sheet（公开入口，由今日页新建入口调用）──

/// 打开复盘编辑 Sheet。
Future<void> showReviewSheet({
  required BuildContext context,
  required ToneTokens tokens,
  required String initial,
  required Future<void> Function(String content) onSubmit,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: tokens.card,
    showDragHandle: true,
    builder: (ctx) =>
        _ReviewSheet(tokens: tokens, initial: initial, onSubmit: onSubmit),
  );
}

class _ReviewSheet extends StatefulWidget {
  const _ReviewSheet({
    required this.tokens,
    required this.initial,
    required this.onSubmit,
  });

  final ToneTokens tokens;
  final String initial;
  final Future<void> Function(String content) onSubmit;

  @override
  State<_ReviewSheet> createState() => _ReviewSheetState();
}

class _ReviewSheetState extends State<_ReviewSheet> {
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
    if (_submitting) return;
    setState(() => _submitting = true);
    final navigator = Navigator.of(context);
    await widget.onSubmit(_controller.text);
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
              Icon(Icons.nightlight_round, color: tokens.primary, size: 22),
              const SizedBox(width: 8),
              Text(
                '今日复盘',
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
              color: tokens.primary.withValues(alpha: 0.055),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: tokens.primary.withValues(alpha: 0.14)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: TextField(
              controller: _controller,
              autofocus: true,
              minLines: 5,
              maxLines: 12,
              decoration: const InputDecoration(
                border: InputBorder.none,
                hintText: '今天有什么收获？',
              ),
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 48,
            child: FilledButton.icon(
              onPressed: _submitting ? null : _submit,
              icon: _submitting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check, size: 18),
              label: Text(_submitting ? '保存中' : '保存'),
            ),
          ),
        ],
      ),
    );
  }
}
