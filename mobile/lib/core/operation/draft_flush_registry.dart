import 'dart:async';

typedef DraftFlusher = Future<void> Function();

/// 活跃编辑器注册草稿冲刷函数；导出/分享先冲刷再取快照。
class DraftFlushRegistry {
  final Map<Object, DraftFlusher> _flushers = {};

  void register(Object owner, DraftFlusher flusher) =>
      _flushers[owner] = flusher;
  void unregister(Object owner) => _flushers.remove(owner);

  Future<void> flushAll() async {
    final errors = <Object>[];
    for (final flusher in List<DraftFlusher>.of(_flushers.values)) {
      try {
        await flusher();
      } catch (error) {
        errors.add(error);
      }
    }
    if (errors.isNotEmpty) {
      throw DraftFlushException(errors);
    }
  }
}

class DraftFlushException implements Exception {
  const DraftFlushException(this.errors);
  final List<Object> errors;

  @override
  String toString() => '仍有草稿未能保存，已停止生成产物';
}
