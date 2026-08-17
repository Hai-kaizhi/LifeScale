import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import 'app_tone.dart';
import 'theme_choice.dart';
import 'tone_theme.dart';

/// 主题状态：当前生效 tone + 用户主题选择（[ThemeChoice]）。
@immutable
class ThemeState {
  const ThemeState({required this.tone, this.choice = ThemeChoice.auto});

  final AppTone tone;
  final ThemeChoice choice;

  /// 是否被用户锁定为固定主题（非 auto）。
  bool get manualLocked => !choice.isAuto;

  ThemeState copyWith({AppTone? tone, ThemeChoice? choice}) =>
      ThemeState(tone: tone ?? this.tone, choice: choice ?? this.choice);
}

/// 全局主题控制器（单一数据源）。
///
/// 启动时读取持久化 [ThemeChoice]，按 choice 推导初始 tone；
/// 每分钟定时器仅在 auto 时检查跨时段（12/18 点）自动切换；
/// app 回前台立即检查；setChoice 持久化并校准 tone。
class ThemeController extends Notifier<ThemeState> with WidgetsBindingObserver {
  Timer? _ticker;
  int? _lastHour;

  @override
  ThemeState build() {
    final choice = _readPersistedChoice();
    final tone = _toneFor(choice);
    _lastHour = DateTime.now().hour;

    _ticker = Timer.periodic(const Duration(seconds: 60), (_) => _tick());
    WidgetsBinding.instance.addObserver(this);

    ref.onDispose(() {
      _ticker?.cancel();
      _ticker = null;
      WidgetsBinding.instance.removeObserver(this);
    });

    return ThemeState(tone: tone, choice: choice);
  }

  ThemeChoice _readPersistedChoice() {
    try {
      final key = ref.read(prefsStoreProvider).getThemeChoiceKey();
      return ThemeChoice.fromPersistKey(key);
    } catch (_) {
      return ThemeChoice.auto;
    }
  }

  AppTone _toneFor(ThemeChoice choice) =>
      choice.fixedTone ?? ToneTheme.toneForNow();

  void _tick() {
    if (!state.choice.isAuto) return;
    final hour = DateTime.now().hour;
    if (hour == _lastHour) return;
    _lastHour = hour;
    final target = ToneTheme.periodOfHour(hour);
    if (target != state.tone) {
      state = state.copyWith(tone: target);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _tick();
    }
  }

  /// 切换主题模式并持久化。
  void setChoice(ThemeChoice choice) {
    _lastHour = DateTime.now().hour;
    state = ThemeState(tone: _toneFor(choice), choice: choice);
    try {
      ref.read(prefsStoreProvider).setThemeChoiceKey(choice.persistKey);
    } catch (_) {
      // 持久化失败忽略，下次启动按默认推导。
    }
  }

  /// 手动切换某个具体 tone（等价于切到对应固定主题）。
  void setTone(AppTone tone) {
    final choice = ThemeChoice.values.firstWhere(
      (c) => c.fixedTone == tone,
      orElse: () => ThemeChoice.dark,
    );
    setChoice(choice);
  }

  /// 解除手动锁定，回到「跟随时间」模式。
  void resetToAuto() => setChoice(ThemeChoice.auto);
}

final themeControllerProvider = NotifierProvider<ThemeController, ThemeState>(
  ThemeController.new,
);
