/// 日期格式化工具（标题「YYYY年M月D日 周X」与 ISO 日期）。
class DateUtil {
  const DateUtil._();

  static const List<String> _weekdays = [
    '周一',
    '周二',
    '周三',
    '周四',
    '周五',
    '周六',
    '周日',
  ];

  /// 今天 ISO 日期 `YYYY-MM-DD`（用于每日卡片文件名与日期标识）。
  static String todayIso([DateTime? now]) {
    final d = now ?? DateTime.now();
    return iso(d);
  }

  /// 每日卡片标题，如「2026年8月5日 周三」。
  static String dailyTitle([DateTime? now]) {
    final d = now ?? DateTime.now();
    return '${d.year}年${d.month}月${d.day}日 ${_weekdays[d.weekday - 1]}';
  }

  /// 指定 ISO 日期（YYYY-MM-DD）的标题，用于回看跳转后今日页头部显示对应日期。
  /// 入参非法时回退到今天的标题。
  static String dailyTitleFor(String isoDate) {
    final d = parseIso(isoDate);
    if (d == null) return dailyTitle();
    return '${d.year}年${d.month}月${d.day}日 ${_weekdays[d.weekday - 1]}';
  }

  /// 解析 YYYY-MM-DD 字符串为 DateTime（仅日期，不含时分）。非法返回 null。
  static DateTime? parseIso(String? date) {
    if (date == null || date.isEmpty) return null;
    return DateTime.tryParse('${date}T00:00:00');
  }

  /// 任意 DateTime → YYYY-MM-DD。
  static String iso(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// 将 YYYY-MM-DD 字符串偏移 [days] 天，返回新的 YYYY-MM-DD。入参非法返回 null。
  static String? plusDays(String date, int days) {
    final base = parseIso(date);
    if (base == null) return null;
    return iso(base.add(Duration(days: days)));
  }
}
