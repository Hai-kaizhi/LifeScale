# LifeScale 跨端共享语料（schema v1）

本目录是 Android Dart 与桌面 Rust 唯一共用的契约语料源。覆盖 Unicode、未知扩展、
图片/附件、重复条目、异常输入和未知文件；两端测试不得维护各自副本。

`invalid-utf8.hex` 描述测试需合成的非法 UTF-8 字节，避免仓库工具改写二进制夹具。
