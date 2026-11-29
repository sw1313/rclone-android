# rclone-android

在 Android 上使用 [rclone](https://rclone.org/) 的挂载与文件管理器。有 Root 时可以把网盘挂成手机目录，供其他 App 直接打开；无 Root 时用内置文件管理器浏览、下载、上传。

本程序以 **GNU GPL v3.0** 发布，见 [LICENSE](LICENSE)。第三方组件保留各自许可证，见 [THIRD_PARTY](THIRD_PARTY.md)。

## 安装

到 [Releases](https://github.com/sw1313/rclone-android/releases/latest) 下载 APK。提供 ARM64 包和包含 arm64-v8a / armeabi-v7a / x86_64 的通用包。

签名一致时可覆盖安装。如果系统提示签名不一致，请先导出 `rclone.conf` 并备份挂载配置和自动规则，再卸载旧版后安装。

需要：

- Android 8.0（API 26）及以上
- 真实挂载：已 Root，并授权本应用
- Magisk 用户请把 **挂载命名空间** 设为 **全局**，然后重启，否则其他 App 看不到挂载目录

首次打开请授予「所有文件访问」。通知用来显示挂载状态，以及下载/上传进度（类似浏览器下载）。不必开省电「无限制」、自启动或定位。

## 功能

- 添加 WebDAV / SFTP / FTP / S3 / alias；Google Drive / OneDrive / Dropbox 可通过导入 `rclone.conf` 配置
- 添加远程时可先用当前表单参数测试连接，不必先保存
- 导入、导出 `rclone.conf`
- 常用 rclone 挂载参数（VFS 缓存、transfers、带宽限制等）
- 首页开关：按 `/proc/1/mountinfo` 中实际可见的挂载显示状态，排除系统重建共享存储后被遮盖的旧挂载
- 自动规则：
  - 仅 WiFi / 仅 VPN / 组合：都按**当前**是否连着判断，开机后也会核对
  - 组合条件例如：指定 WiFi 已断开，并且 Tailscale 已连接，才挂；开 Clash 不会命中 Tailscale
  - VPN 按系统登记的**应用包名**区分（Clash、Tailscale 的磁贴开关也算，不看应用是否在前台）。规则请填应用名或包名，例如 `Tailscale` / `com.tailscale.ipn`；不要填 `tun0`，也不要填 `*`（`*` 会匹配任意 VPN）。只登记过、还没连上的不算已连接
  - WiFi 以系统 `Wifi is connected to` 为准，并且网卡要 `up`、有 IPv4（与 [box_for_magisk](https://github.com/taamarin/box_for_magisk) 相同）。具名 SSID 必须整名相等
  - 看门狗对每个盘只算一个结果：有挂载条件成立就挂，否则卸。卸载规则不再和挂载规则互撕，也不会因为「有个 VPN」就保盘
- 开机自启 / 看门狗：有 Root 时写入 Magisk 模块「rclone 挂载看门狗」。挂载和卸载由模块进程完成，不依赖 App 保活。可在 Magisk 模块列表里删除；卸载本应用后模块也会自行消失
- 系统返回不会退出应用：文件页先回上级，其他页先回挂载页，首页退到后台
- 断网时可以用懒卸载关掉挂载。主挂载消失后也会清理残留绑定，并检查卸载结果。
- 无 Root 时可使用内置文件管理器。App 退到后台且没有文件操作时，15 秒后停止文件管理服务。传输完成前保留通知和服务，独立的 FUSE 挂载继续可用。
- 新挂载默认关闭云端变更轮询，每 10 分钟清理一次 VFS 缓存。其他客户端修改的云端文件在目录缓存过期、再次访问时刷新。可在挂载的额外参数中覆盖这两个间隔。

## 从源码构建

1. 安装项目所需的 Flutter、Android SDK、Android NDK r28c（28.2.13676358）、Git 和 Go（本次构建使用 1.26.11）。
2. 在 Windows 上运行下面的脚本。它从固定提交编译 rclone 和 fusermount，逐一检查 ELF 加载段对齐后放入 `jniLibs`。APK 安装时会解压这两个可执行文件。

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\fetch_binaries.ps1
```

3. 连接设备后：

```powershell
flutter pub get
flutter run
```

rclone 与 fusermount 的构建产物不进 Git。首次构建或更换原生依赖后需重新运行脚本。

先用 `flutter build apk --release` 构建并保存通用包。在 PowerShell 中构建同版本号的 ARM64 包：

```powershell
Push-Location android
try {
    .\gradlew.bat :app:assembleRelease '-Ptarget-platform=android-arm64' '-Pdisable-abi-filtering=true' '-PrcloneArm64Only=true'
} finally {
    Pop-Location
}
```

## Root 与 Magisk

真实挂载需要同时满足：

1. 设备已 Root，并授权本应用
2. Magisk 挂载命名空间为全局
3. 内核提供 `/dev/fuse`

部分机型上 `fusermount` 可能不兼容。小米 / HyperOS 会冻结或杀掉 App 进程（包括用 `su` 从应用里拉起的 rclone）。因此真实挂载改由 Magisk 模块看门狗负责：rclone 跑在模块自己的进程里，强制关闭本应用不会卸盘。网不通时打开应用关掉对应开关即可。

看门狗按**网络事件**工作，不是定时轮询：

- App 在时：用系统 `NetworkCallback` 收 WiFi / VPN 变化，再通知模块执行
- App 被冻或被杀时：模块用 `inotifyd` 监听 `/data/misc/net`（路由表变化），例如开关 WiFi、用磁贴打开 Tailscale
- 两种网络事件共用 3 秒合并窗口，核对时读取最新网络状态。
- 规则和 `rclone.conf` 会同步一份到模块目录（设备加密分区，解锁前也能读）。开机同时读清 WiFi 和 VPN 再按规则核对：指定 WiFi 已连接就挂载；未连接该 WiFi 且指定 VPN（如 Tailscale）已连接时也会挂载；WiFi 与 VPN 都明确未连接就结束。只有某一边还在起来，或该挂还没挂上，才会再试一小会儿，之后交给网络变化监听
- 规则按当前状态执行：指定 WiFi 还连着但挂载进程没了，会补挂；指定 WiFi 已断开且当前 VPN 对不上挂载规则，会卸掉
- 本应用不再常驻前台服务。通知栏常驻显示已挂载或尚未挂载；文件传输才短暂拉起 `dataSync` 进度通知，传完即停

模块路径为 `/data/adb/modules/rclone-android`。不想后台挂载时，可在 Magisk 里删除该模块，或在应用设置里关掉「开机自启」。

VPN 须是系统 `VpnService`（Tailscale、Clash 等）。看门狗用 `dumpsys vpn_management` 读当前活动包名来区分是哪一个，网卡名只作旁证。用 `ip link add` 假造的网卡不会进 Android 路由表，看门狗也收不到。

## 许可证

Copyright (C) 2026 sw1313

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program. If not, see <https://www.gnu.org/licenses/>.

完整文本见 [LICENSE](LICENSE)。

本仓库**不是** rclone 官方项目。rclone 本身是 MIT 许可证，由 Nick Craig-Wood 与贡献者开发：<https://github.com/rclone/rclone>。

随 APK 分发的 `librclone.so` 与 `libfusermount.so` 分别从 rclone 和 libfuse 源码构建。版本、源码和许可证见 [THIRD_PARTY.md](THIRD_PARTY.md)。

## 免责声明

使用 Root、FUSE 挂载和第三方网盘有数据损坏或丢失的风险。作者不对使用本软件造成的任何损失负责。
