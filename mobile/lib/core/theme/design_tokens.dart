import 'package:flutter/material.dart';

/// 桌面端对齐的设计语义 token（单一可信源）。
///
/// 对齐桌面端 `lifescale-desktop/src/styles/global.css` 的语义层（Layer 2）。
/// 当前为**单一暖琥珀主题**（无时段切换、无暗色），与桌面端视觉一致。
///
/// 色调方向：温暖陪伴 · 沉静专注 · 档案可信赖（暖琥珀在暖中性背景上）。
/// 刻意避开冷蓝/冷紫与高饱和促销色。
///
/// ⭐ 主题切换预留：未来实现"主题功能"时，只需把本文件的常量换成另一组
/// （例如暗色主题），UI 代码不用动——所有取色都经 [DesignTokens] 语义常量。
abstract final class DesignTokens {
  // —— 品牌 / 主色（档案琥珀 archive-amber）——
  /// 主色：暖琥珀，按钮/强调/选中态。
  static const Color primary = Color(0xFFE89651);

  /// 主色悬浮态（深一档）。
  static const Color primaryHover = Color(0xFFB87A52);

  /// 主色淡背景（选中行底色、标签底色）。
  static const Color primarySoft = Color(0xFFFDF3EC);

  /// 次要强调色（暖陶土，用于装饰/次级强调）。
  static const Color accent = Color(0xFFDBA078);

  // —— 背景与表面（暖中性 / 奶油）——
  /// 主背景：奶油白。
  static const Color bg = Color(0xFFFAFAF7);

  /// 卡片/弹层表面：纯白。
  static const Color surface = Color(0xFFFFFFFF);

  /// 暖表面（极淡奶油，用于次级卡片）。
  static const Color surfaceWarm = Color(0xFFFFFEFA);

  /// 凸起表面（输入框、悬浮卡片）。
  static const Color elevated = Color(0xFFF5F2EB);

  // —— 分隔线 / 边框 ——
  /// 常规边框。
  static const Color border = Color(0xFFEDE9E0);

  /// 强边框（聚焦、强调容器）。
  static const Color borderStrong = Color(0xFFD9D2C7);

  /// 分割线。
  static const Color divider = Color(0xFFEEE8DF);

  // —— 文字（暖深棕系）——
  /// 正文文字：深墨棕。
  static const Color text = Color(0xFF3D362F);

  /// 次级文字（副标题、辅助说明）。
  static const Color textSecondary = Color(0xFF6B6358);

  /// 弱化文字（占位、禁用）。
  static const Color textMuted = Color(0xFF81766A);

  // —— 语义色 ——
  /// 成功（完成、保存成功）。
  static const Color success = Color(0xFF3F8F5C);

  /// 警告（待处理、注意）。
  static const Color warning = Color(0xFFD98E2B);

  /// 错误（删除、失败）。
  static const Color error = Color(0xFFC0504D);

  /// 信息/链接。
  static const Color info = Color(0xFF3E7CB1);

  // —— 阴影（暖色调，低透明度，对齐桌面端 soft shadow）——
  /// 卡片阴影颜色（暖棕、极淡）。
  static const Color shadowColor = Color(0x1A2B2620); // rgb(43 38 32 / 10%)

  /// 遮罩背景色（弹层半透明遮罩）。
  static const Color scrim = Color(0x592B2620); // rgb(43 38 32 / 35%)

  // —— 日程性质色（稳定不随主题变；绿/蓝/紫对应 生活/工作/学习）——
  /// 生活 = 绿。
  static const Color categoryLife = Color(0xFF3F8F5C);

  /// 工作 = 蓝。
  static const Color categoryWork = Color(0xFF3E7CB1);

  /// 学习 = 紫。
  static const Color categoryStudy = Color(0xFF8B5CF6);

  // —— 圆角（对齐桌面：卡片12 / 按钮·输入8）——
  static const double radiusCard = 12;
  static const double radiusControl = 8;
  static const double radiusPill = 999;

  // —— 字号（对齐桌面 Minor Third 1.2 字阶，rem→px）——
  static const double fsMicro = 9; // 0.5625rem 微标签
  static const double fsXxs = 10; // 0.625rem 徽章/元信息
  static const double fsXs = 11; // 0.6875rem 说明
  static const double fsSm = 12; // 0.75rem 小号正文
  static const double fsBody = 14; // 0.875rem 正文
  static const double fsH4 = 16; // 1rem 段标题
  static const double fsH3 = 18; // 1.125rem
  static const double fsH2 = 21; // 1.3125rem 区块标题
  static const double fsStat = 24; // 1.5rem 统计数字
}

/// 时段问候（凌晨/早晨/上午/中午/下午/晚上，标准六时段）。
///
/// 用于今日页左上角问候文案。时段划分（按本地小时）：
/// 00:00–06:00 凌晨 / 06:00–09:00 早晨 / 09:00–12:00 上午 /
/// 12:00–14:00 中午 / 14:00–18:00 下午 / 18:00–24:00 晚上。
class GreetingPeriod {
  const GreetingPeriod._(this.label, this.startHour, this.endHour);

  /// 时段名（中文）。
  final String label;

  /// 起始小时（含），结束小时（不含）。
  final int startHour;
  final int endHour;

  static const weeHours = GreetingPeriod._('凌晨', 0, 6);
  static const morning = GreetingPeriod._('早晨', 6, 9);
  static const forenoon = GreetingPeriod._('上午', 9, 12);
  static const noon = GreetingPeriod._('中午', 12, 14);
  static const afternoon = GreetingPeriod._('下午', 14, 18);
  static const evening = GreetingPeriod._('晚上', 18, 24);

  static const List<GreetingPeriod> all = [
    weeHours,
    morning,
    forenoon,
    noon,
    afternoon,
    evening,
  ];

  /// 按本地小时取当前时段。
  static GreetingPeriod ofHour(int hour) {
    for (final p in all) {
      if (hour >= p.startHour && hour < p.endHour) return p;
    }
    return evening; // 兜底
  }

  /// 当前时段问候语（如"晚上好"）。
  static String greetingForNow() {
    final label = ofHour(DateTime.now().hour).label;
    return '$label好';
  }
}
