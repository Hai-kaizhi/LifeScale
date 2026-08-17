import 'dart:io';

import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 测试辅助：初始化临时 app-private vault + sqflite FFI。
///
/// 每个测试用例在 setUp 中调用 [TestEnv.setUp]，tearDown 中调用 [TestEnv.tearDown]。
class TestEnv {
  TestEnv._(this.tmpRoot);

  final Directory tmpRoot;

  static Future<TestEnv> setUp() async {
    // sqflite FFI 初始化（桌面跑单测用）。
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    // 临时 vault 根目录。
    final tmp = await Directory.systemTemp.createTemp('lifescale_test_');
    await AppPaths.initForTest(tmp);
    return TestEnv._(tmp);
  }

  Future<void> tearDown() async {
    try {
      await tmpRoot.delete(recursive: true);
    } catch (_) {
      // 忽略清理失败。
    }
  }

  /// 仓库根绝对路径。
  String get vaultRootPath => AppPaths.vaultRoot.path;

  /// 在 vault 下写一个测试文件（绕过 VaultStorage，直接落盘，模拟外部写入）。
  Future<void> writeExternalFile(String relativePath, String content) async {
    // 用 p.context.separator 适配平台，避免 Platform.path 在 web 测试环境不可用。
    final abs = p.joinAll(<String>[vaultRootPath, ...relativePath.split('/')]);
    final f = File(abs);
    await f.parent.create(recursive: true);
    await f.writeAsString(content);
  }

  Future<void> writeExternalBytes(String relativePath, List<int> bytes) async {
    final abs = p.joinAll(<String>[vaultRootPath, ...relativePath.split('/')]);
    final file = File(abs);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
  }
}
