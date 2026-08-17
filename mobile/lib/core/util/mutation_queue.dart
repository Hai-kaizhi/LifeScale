import 'dart:async';

/// 按 key 串行化 read-modify-write 工作。
///
/// 今日页可能从不同 widget 编辑同一 Daily Markdown 的不同段。按 vault 路径
/// 串行化使每次变更读取最新本地文件，防止旧写入覆盖前序操作（RINF202-5）。
class MutationQueue {
  final Map<String, Future<void>> _chains = {};

  Future<T> run<T>(String key, Future<T> Function() task) {
    final previous = _chains[key] ?? Future<void>.value();
    final completer = Completer<T>();

    final next = previous.catchError((Object _) {}).then((_) async {
      try {
        completer.complete(await task());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });

    _chains[key] = next.whenComplete(() {
      if (_chains[key] == next) {
        _chains.remove(key);
      }
    });

    return completer.future;
  }
}
