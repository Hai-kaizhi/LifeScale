import 'package:connectivity_plus/connectivity_plus.dart';

/// 网络可用性门控。蜂窝与 Wi‑Fi 均允许同步，仅无网络时暂停。
///
/// 设计：监听 connectivity_plus 的网络变化事件，缓存最新网络类型，
/// shouldAllowSync 为同步 getter（基于缓存判断），供 SyncEngine 在循环中直接判断。
class NetworkGuard {
  NetworkGuard() {
    // 启动即订阅网络变化，缓存最新状态
    Connectivity().onConnectivityChanged.listen((results) {
      _current = results;
      for (final l in _listeners) {
        l();
      }
    });
    // 异步初始化当前状态
    Connectivity().checkConnectivity().then((r) => _current = r);
  }

  List<ConnectivityResult> _current = [ConnectivityResult.none];
  final _listeners = <void Function()>[];

  bool get shouldAllowSync => _current.any((r) => r != ConnectivityResult.none);

  /// 监听网络/开关变化（供 SyncEngine 续传触发）。
  void addListener(void Function() listener) {
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }
}
