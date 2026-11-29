# 第三方组件说明

本程序（rclone-android）以 GNU GPL v3.0 发布。下列组件不是本仓库的原创代码，继续适用其各自许可证。分发 APK 或重新打包时，请一并保留这些声明。

## rclone

- 项目：<https://github.com/rclone/rclone>
- 网站：<https://rclone.org/>
- 版权：Copyright (C) 2012 Nick Craig-Wood <http://www.craig-wood.com/nick/>
- 许可证：[MIT](https://github.com/rclone/rclone/blob/master/COPYING)
- 本应用从 [rclone v1.75.0 源码](https://github.com/rclone/rclone/tree/9ee9d0a0cafd5e5fe3b271d2280b090ab6e64048) 编译 Android 可执行文件，以 `librclone.so` 打入 APK，运行 `rclone rcd` 与 `rclone mount`。

MIT 允许再分发二进制。本仓库未修改 rclone 源码；完整源码请到 rclone 仓库获取。

## fusermount（libfusermount.so）

- 构建源码：[libfuse 2.9.9](https://github.com/libfuse/libfuse/tree/d04687923194d906fe5ad82dcd546c9807bf15b6)，使用 `util/fusermount.c` 与 `lib/mount_util.c`。
- 许可证见上游 [COPYING](https://github.com/libfuse/libfuse/blob/fuse-2.9.9/COPYING) 和 [COPYING.LIB](https://github.com/libfuse/libfuse/blob/fuse-2.9.9/COPYING.LIB)。
- 本应用用法：复制为 `fusermount` / `fusermount3` 供 `rclone mount` 调用

两项原生程序的构建参数均在 [构建脚本](scripts/fetch_binaries.ps1) 中。

## libsu

- 项目：<https://github.com/topjohnwu/libsu>
- 版权：John Wu (topjohnwu) 及贡献者
- 许可证：[Apache License 2.0](https://github.com/topjohnwu/libsu/blob/master/LICENSE)
- 本应用用法：以 `FLAG_MOUNT_MASTER` 执行 Root 命令，完成 FUSE 挂载与 bind

Apache-2.0 与 GPL-3.0 可以组合使用。libsu 本身仍按 Apache-2.0 授权。

## Flutter 与 Dart 包

- Flutter 引擎与框架：[BSD 3-Clause](https://github.com/flutter/flutter/blob/master/LICENSE)，Google LLC
- 主要 Dart 依赖（见 `pubspec.yaml`）：
  - `flutter_riverpod` — MIT
  - `http` — BSD 3-Clause
  - `file_picker` — MIT
  - `intl` — BSD 3-Clause
  - `path` — BSD 3-Clause
  - `cupertino_icons` — MIT

完整列表以 `pubspec.lock` 为准。

## AndroidX

`androidx.core:core-ktx` 等 AndroidX 库为 Apache License 2.0。

## 商标

rclone、Flutter、Magisk、Tailscale 等名称为其各自所有者的商标。本项目与这些组织无官方从属关系。
