# LifeScale Mobile（Flutter / Android）

LifeScale 的移动端：随手速记 + 多端云同步的 Android 客户端（Flutter 3 · Riverpod · go_router · dio · sqflite）。

## 开发

前置：Flutter SDK 3.x、Android SDK。

```bash
flutter pub get
flutter run                                   # 连接设备/模拟器
flutter test                                  # 运行测试
flutter build apk --release --dart-define=LIFESCALE_API_BASE=https://api.example.com
```

- Android 模拟器访问宿主机后端：`--dart-define=LIFESCALE_API_BASE=http://10.0.2.2:18080`
- API 地址在构建期通过 `--dart-define=LIFESCALE_API_BASE` 注入，代码中不硬编码

## 说明

- 本地索引使用 SQLite + FTS5（可重建的衍生缓存，真相源在后端与文件层，见 [docs/file-architecture.md](../docs/file-architecture.md)）
- release 构建默认使用 debug 签名；正式分发前请生成专属 keystore 并配置 `android/key.properties`
