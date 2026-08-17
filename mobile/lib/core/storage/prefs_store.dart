import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// 非敏感本地偏好（v0.2 本地优先，无账号无同步）。
///
/// 仅保留 deviceId（一次性生成，永久稳定）+ 主题选择。
/// 旧移动端的 user/lastCursor 已移除（属账号/同步，v0.3/v0.4）。
class PrefsStore {
  PrefsStore(this._prefs);

  static const String _kDeviceId = 'lifescale.device.id';
  static const String _kThemeChoice = 'lifescale.theme.choice';
  static const String _kExportNoticeShown = 'lifescale.export.notice.shown';
  static const String _kShareSourceEnabled = 'lifescale.share.source.enabled';

  final SharedPreferences _prefs;

  /// 读取或首次生成 deviceId（UUID v4），后续稳定不变。
  String getOrCreateDeviceId() {
    var id = _prefs.getString(_kDeviceId);
    if (id == null || id.isEmpty) {
      id = const Uuid().v4();
      _prefs.setString(_kDeviceId, id);
    }
    return id;
  }

  /// 读取主题选择持久键（默认 auto）。
  String? getThemeChoiceKey() => _prefs.getString(_kThemeChoice);

  Future<void> setThemeChoiceKey(String key) =>
      _prefs.setString(_kThemeChoice, key);

  bool get exportNoticeShown => _prefs.getBool(_kExportNoticeShown) ?? false;
  Future<void> markExportNoticeShown() =>
      _prefs.setBool(_kExportNoticeShown, true);

  bool get shareSourceEnabled => _prefs.getBool(_kShareSourceEnabled) ?? true;
  Future<void> setShareSourceEnabled(bool value) =>
      _prefs.setBool(_kShareSourceEnabled, value);
}
