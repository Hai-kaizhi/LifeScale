/// 时段色调枚举（复用旧移动端，与业务真相/同步无关）。
///
/// 全 App 的色调真相统一收敛到 [AppTone]。三套预设：早晨 / 下午 / 夜晚。
enum AppTone {
  morning('早晨'),
  afternoon('下午'),
  night('夜晚');

  const AppTone(this.label);

  /// 用于切换控件与设置的中文展示名。
  final String label;

  /// 是否为暗色基调（早晨/下午浅色，夜晚暗色）。
  bool get isDark => this == AppTone.night;
}
