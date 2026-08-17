import 'app_tone.dart';
import 'design_tokens.dart';
import 'tone_tokens.dart';

/// 时段主题注册中心（Strategy + Token 模式）。
///
/// ⭐ 当前为**单一暖琥珀主题**（对齐桌面端 `global.css`）：三组 [AppTone]
/// 色值已统一为暖琥珀，时段切换不再带来视觉差异，仅为未来"主题功能"预留接口。
/// 想新增/切换主题时，只改这里的色值或新增一组 [ToneTokens]，UI 代码不动。
///
/// 色值来源：[DesignTokens]（桌面端语义 token 单一可信源）。
abstract final class ToneTheme {
  static ToneTokens of(AppTone tone) {
    switch (tone) {
      case AppTone.morning:
        return warm;
      case AppTone.afternoon:
        return warm;
      case AppTone.night:
        return warm;
    }
  }

  /// 暖琥珀主题（与桌面端一致；三组 tone 共用，消除橙/蓝/紫时段差异）。
  ///
  /// primary=#E89651 / 背景=奶油 #FAFAF7 / 文字=深墨棕 #3D362F / 暖影。
  /// isDark=false（不做暗色）。
  static const ToneTokens warm = ToneTokens(
    tone: AppTone.morning,
    name: 'warm',
    label: '暖琥珀',
    primary: DesignTokens.primary,
    secondary: DesignTokens.accent,
    text: DesignTokens.text,
    muted: DesignTokens.textMuted,
    card: DesignTokens.surface,
    cardBorder: DesignTokens.border,
    background: [DesignTokens.bg, DesignTokens.surfaceWarm, DesignTokens.bg],
    backgroundAsset: '',
    bottomNav: DesignTokens.surface,
    bottomNavBorder: DesignTokens.border,
    scrim: [DesignTokens.scrim, DesignTokens.scrim, DesignTokens.scrim],
    success: DesignTokens.success,
    error: DesignTokens.error,
    warning: DesignTokens.warning,
    info: DesignTokens.info,
    taskDone: DesignTokens.success,
    taskPart: DesignTokens.warning,
  );

  /// 旧时段判定保留（不再影响视觉，三组色值相同）；为未来主题切换留接口。
  static AppTone periodOfHour(int hour) {
    if (hour < 12) return AppTone.morning;
    if (hour < 18) return AppTone.afternoon;
    return AppTone.night;
  }

  /// 取当前时刻对应的时段（视觉上等价，接口预留）。
  static AppTone toneForNow() => periodOfHour(DateTime.now().hour);
}
