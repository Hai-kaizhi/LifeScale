import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/theme/design_tokens.dart';
import '../../../../core/theme/tone_theme_extension.dart';
import '../../domain/today_state.dart';
import 'today_widgets.dart';

/// 今日概览面板：圆环进度（任务完成率）+ 任务/快记/复盘指标行。
///
/// 参考老项目 `_OverviewPanel` + `ProgressRing`，用新 [DesignTokens] 暖琥珀。
/// 放在今日日程段上方，一眼看今日完成度。
class OverviewSection extends StatelessWidget {
  const OverviewSection({super.key, required this.state});

  final TodayState state;

  @override
  Widget build(BuildContext context) {
    final tokens = ToneThemeExtension.of(context);
    final done = state.completedTaskCount;
    final total = state.taskCount;
    final noteCount = state.draft?.quickNotes.length ?? 0;
    final reviewDone = (state.draft?.review.content ?? '').trim().isNotEmpty;

    return GlassPanel(
      tokens: tokens,
      child: Row(
        children: [
          ProgressRing(
            progress: state.progress,
            color: DesignTokens.primary,
            size: 72,
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _MetricLine(
                  icon: Icons.check_circle_outline,
                  text: total == 0 ? '暂无任务' : '任务 $done / $total',
                ),
                _MetricLine(
                  icon: Icons.edit_note_outlined,
                  text: '快速记录 $noteCount 条',
                ),
                _MetricLine(
                  icon: Icons.nightlight_round,
                  text: reviewDone ? '复盘已填写' : '复盘待填写',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 圆环进度（中心显示百分比，对齐老项目 ProgressRing）。
///
/// 用 [TweenAnimationBuilder] 让进度变化丝滑过渡（避免勾选任务时环抖动/跳变）。
class ProgressRing extends StatelessWidget {
  const ProgressRing({
    super.key,
    required this.progress,
    required this.color,
    this.size = 72,
  });

  final double progress;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final clamped = progress.clamp(0.0, 1.0);
    return SizedBox(
      width: size,
      height: size,
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0.0, end: clamped),
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
        builder: (context, value, _) {
          return Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: Size.square(size),
                painter: _RingPainter(progress: value, color: color),
              ),
              Text(
                '${(value * 100).round()}%',
                style: TextStyle(
                  fontSize: size * 0.24,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.12;
    final rect =
        Offset(stroke / 2, stroke / 2) &
        Size(size.width - stroke, size.height - stroke);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = color.withValues(alpha: 0.16);
    final active = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawArc(rect, -math.pi / 2, math.pi * 2, false, base);
    canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * progress, false, active);
  }

  @override
  bool shouldRepaint(covariant _RingPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}

/// 单行指标（图标 + 文本）。
class _MetricLine extends StatelessWidget {
  const _MetricLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          Icon(icon, color: DesignTokens.primary, size: 16),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                color: DesignTokens.textSecondary,
                fontSize: DesignTokens.fsSm,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
