import 'package:flutter/material.dart';

import 'app_tone.dart';

/// 单套时段主题的全部配色 token。
///
/// 把全 App 用到的颜色收敛为「语义命名」而非具体色值，新增主题只需填一组
/// [ToneTokens]，无需改动 UI 代码。
class ToneTokens {
  const ToneTokens({
    required this.tone,
    required this.name,
    required this.label,
    required this.primary,
    required this.secondary,
    required this.text,
    required this.muted,
    required this.card,
    required this.cardBorder,
    required this.background,
    required this.backgroundAsset,
    required this.bottomNav,
    required this.bottomNavBorder,
    required this.scrim,
    required this.success,
    required this.error,
    required this.warning,
    required this.info,
    required this.taskDone,
    required this.taskPart,
  });

  final AppTone tone;
  final String name;
  final String label;

  // —— 基础色 ——
  final Color primary;
  final Color secondary;
  final Color text;
  final Color muted;
  final Color card;
  final Color cardBorder;

  /// 背景渐变色（自上而下）。
  final List<Color> background;

  /// 背景插画资源路径（v0.2 无插画资产，留空，背景用渐变色）。
  final String backgroundAsset;

  final Color bottomNav;
  final Color bottomNavBorder;

  /// 背景图之上的 scrim 渐变（提升前景对比度）。
  final List<Color> scrim;

  // —— 语义色 ——
  final Color success;
  final Color error;
  final Color warning;
  final Color info;
  final Color taskDone;
  final Color taskPart;

  /// 便捷别名：暗色基调判定。
  bool get isDark => tone.isDark;
}
