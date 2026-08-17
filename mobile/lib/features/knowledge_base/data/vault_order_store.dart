import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../../core/storage/app_paths.dart';

/// 知识库列表的本机排序元数据。
///
/// 它位于 `.lifescale`，不是用户文档，不进入导出或分享；清缓存时也不会
/// 被删除。除了用户手动顺序，还保存文件第一次被识别时的创建时间，
/// 避免文件内容修改后默认排序跳动。
class VaultOrderStore {
  static Future<void> _tail = Future<void>.value();

  Future<List<String>> readOrder(String directory) {
    return _serialized(() async {
      final data = await _read();
      return List<String>.from(data.orders[directory] ?? const <String>[]);
    });
  }

  Future<void> writeOrder(String directory, List<String> paths) {
    return _serialized(() async {
      final data = await _read();
      data.orders[directory] = List<String>.from(paths);
      await _write(data);
    });
  }

  Future<Map<String, DateTime>> ensureCreatedAt(
    Map<String, DateTime> fallbacks,
  ) {
    return _serialized(() async {
      final data = await _read();
      var changed = false;
      final result = <String, DateTime>{};
      for (final entry in fallbacks.entries) {
        var millis = data.createdAt[entry.key];
        if (millis == null) {
          millis = entry.value.millisecondsSinceEpoch;
          data.createdAt[entry.key] = millis;
          changed = true;
        }
        result[entry.key] = DateTime.fromMillisecondsSinceEpoch(millis);
      }
      if (changed) await _write(data);
      return result;
    });
  }

  Future<void> registerCreated(String path, DateTime createdAt) {
    return _serialized(() async {
      final data = await _read();
      data.createdAt.putIfAbsent(path, () => createdAt.millisecondsSinceEpoch);
      await _write(data);
    });
  }

  Future<void> replacePath(String oldPath, String newPath) {
    return _serialized(() async {
      final data = await _read();
      String replace(String value) => value == oldPath
          ? newPath
          : value.startsWith('$oldPath/')
          ? '$newPath${value.substring(oldPath.length)}'
          : value;
      data.createdAt = {
        for (final entry in data.createdAt.entries)
          replace(entry.key): entry.value,
      };
      data.orders = {
        for (final entry in data.orders.entries)
          replace(entry.key): entry.value.map(replace).toSet().toList(),
      };
      await _write(data);
    });
  }

  Future<void> removePath(String path) {
    return _serialized(() async {
      final data = await _read();
      bool retained(String value) =>
          value != path && !value.startsWith('$path/');
      data.createdAt.removeWhere((key, _) => !retained(key));
      data.orders.removeWhere((key, _) => !retained(key));
      for (final order in data.orders.values) {
        order.removeWhere((value) => !retained(value));
      }
      await _write(data);
    });
  }

  Future<T> _serialized<T>(Future<T> Function() action) async {
    final previous = _tail;
    final release = Completer<void>();
    _tail = previous.whenComplete(() => release.future);
    await previous;
    try {
      return await action();
    } finally {
      release.complete();
    }
  }

  Future<_OrderData> _read() async {
    final file = File(AppPaths.vaultOrderPath);
    if (!await file.exists()) return _OrderData.empty();
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return _OrderData.empty();
      return _OrderData.fromJson(decoded);
    } catch (_) {
      // 排序元数据损坏不影响文档浏览，回退到创建时间顺序。
      return _OrderData.empty();
    }
  }

  Future<void> _write(_OrderData data) async {
    final file = File(AppPaths.vaultOrderPath);
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(data.toJson()), flush: true);
  }
}

class _OrderData {
  _OrderData({required this.orders, required this.createdAt});

  factory _OrderData.empty() => _OrderData(orders: {}, createdAt: {});

  factory _OrderData.fromJson(Map<String, dynamic> json) {
    final rawOrders = json['orders'];
    final rawCreatedAt = json['createdAt'];
    return _OrderData(
      orders: rawOrders is Map
          ? rawOrders.map(
              (key, value) => MapEntry(
                key.toString(),
                value is List
                    ? value.map((item) => item.toString()).toList()
                    : <String>[],
              ),
            )
          : {},
      createdAt: rawCreatedAt is Map
          ? rawCreatedAt.map(
              (key, value) => MapEntry(
                key.toString(),
                value is int ? value : int.tryParse(value.toString()) ?? 0,
              ),
            )
          : {},
    );
  }

  Map<String, List<String>> orders;
  Map<String, int> createdAt;

  Map<String, Object> toJson() => {
    'schemaVersion': 1,
    'orders': orders,
    'createdAt': createdAt,
  };
}
