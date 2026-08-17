import 'package:flutter/material.dart';

import '../../core/theme/design_tokens.dart';
import '../../core/theme/tone_tokens.dart';

/// 跨 feature 共享的基础组件（v0.2.2 从今日页抽离，知识库/回看/搜索/回收站复用）。
///
/// 对齐桌面端暖琥珀视觉，使用 [ToneTokens] + [DesignTokens]。

/// 卡片容器（圆角 12、暖色细边框、暖棕低透明阴影）。
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.tokens,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(16, 14, 16, 16),
    this.margin = const EdgeInsets.only(bottom: 14),
  });

  final ToneTokens tokens;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: DesignTokens.surface,
        borderRadius: BorderRadius.circular(DesignTokens.radiusCard),
        border: Border.all(color: DesignTokens.border),
        boxShadow: [
          BoxShadow(
            color: DesignTokens.shadowColor.withValues(alpha: 0.07),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: child,
    );
  }
}

/// 段落标题：左侧加粗标题 + 右侧可选操作按钮。
class PanelTitle extends StatelessWidget {
  const PanelTitle({
    super.key,
    required this.tokens,
    required this.title,
    this.actionLabel,
    this.onAction,
  });

  final ToneTokens tokens;
  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              color: tokens.text,
              fontSize: 17,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        if (actionLabel != null && onAction != null)
          TextButton(
            onPressed: onAction,
            child: Text(
              actionLabel!,
              style: TextStyle(
                color: tokens.primary,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
      ],
    );
  }
}

/// 段内空状态提示。
class InlineEmpty extends StatelessWidget {
  const InlineEmpty({super.key, required this.tokens, required this.text});

  final ToneTokens tokens;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
      decoration: BoxDecoration(
        color: tokens.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(color: tokens.muted, fontSize: 13),
      ),
    );
  }
}

/// 加载骨架卡片（4 张占位）。
class SkeletonCards extends StatelessWidget {
  const SkeletonCards({super.key, required this.tokens});

  final ToneTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var i = 0; i < 4; i++)
          GlassPanel(
            tokens: tokens,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonLine(tokens: tokens, widthFraction: 0.4),
                const SizedBox(height: 14),
                SkeletonLine(tokens: tokens, widthFraction: 0.9),
                const SizedBox(height: 10),
                SkeletonLine(tokens: tokens, widthFraction: 0.7),
              ],
            ),
          ),
      ],
    );
  }
}

class SkeletonLine extends StatelessWidget {
  const SkeletonLine({
    super.key,
    required this.tokens,
    this.widthFraction = 1.0,
  });

  final ToneTokens tokens;
  final double widthFraction;

  @override
  Widget build(BuildContext context) {
    return FractionallySizedBox(
      alignment: Alignment.centerLeft,
      widthFactor: widthFraction,
      child: Container(
        height: 14,
        decoration: BoxDecoration(
          color: tokens.primary.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(999),
        ),
      ),
    );
  }
}

/// 段错误/加载失败状态面板。
class StatePanel extends StatelessWidget {
  const StatePanel({
    super.key,
    required this.tokens,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final ToneTokens tokens;
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      tokens: tokens,
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 28),
      child: Column(
        children: [
          Icon(icon, size: 48, color: tokens.muted),
          const SizedBox(height: 14),
          Text(
            title,
            style: TextStyle(
              color: tokens.text,
              fontSize: 18,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: tokens.muted, fontSize: 13, height: 1.6),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: onAction,
              icon: const Icon(Icons.refresh, size: 18),
              label: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

/// 性质标签颜色（生活=绿 / 工作=蓝 / 学习=紫，稳定不随色调变化）。
Color categoryColor(String category) {
  switch (category) {
    case 'life':
      return const Color(0xFF22C55E);
    case 'work':
      return const Color(0xFF3B82F6);
    case 'study':
      return const Color(0xFF8B5CF6);
    default:
      return const Color(0xFF8A8A8A);
  }
}

/// 性质中文标签。
String categoryLabel(String category) {
  switch (category) {
    case 'life':
      return '生活';
    case 'work':
      return '工作';
    case 'study':
      return '学习';
    default:
      return category;
  }
}

/// 通用底部居中消息提示卡（非阻塞，用于空态、异常文件隔离提示等）。
class HintBanner extends StatelessWidget {
  const HintBanner({
    super.key,
    required this.tokens,
    required this.text,
    this.icon = Icons.info_outline,
    this.color,
  });

  final ToneTokens tokens;
  final String text;
  final IconData icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? tokens.warning;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(18, 4, 18, 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(icon, color: c, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: tokens.text, fontSize: 12, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}
