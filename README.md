<div align="center">

<img src="assets/branding/wplayer_logo.png" width="112" alt="wPlayer Logo" />

# wPlayer · 知音阁

**一款精致、纯本地的 Android 音乐播放器**

**简体中文** | [English](README.en.md)

基于 Flutter 构建，专注本地音乐管理与沉浸式播放体验。无账号、无广告、无遥测，所有数据都留在你的设备上。

[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Android](https://img.shields.io/badge/Android-7.0%2B-3DDC84?logo=android&logoColor=white)](https://www.android.com)
[![License](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Release](https://img.shields.io/github/v/release/wadv-code/wplayer?display_name=tag)](https://github.com/wadv-code/wplayer/releases/latest)
[![Stars](https://img.shields.io/github/stars/wadv-code/wplayer?style=flat)](https://github.com/wadv-code/wplayer/stargazers)

[下载安装](#-下载安装) · [功能特性](#-功能特性) · [界面预览](#-界面预览) · [从源码构建](#-从源码构建) · [参与贡献](CONTRIBUTING.md)

</div>

---

## 📱 界面预览

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/home.png" width="300" alt="曲库首页" /><br />
      <sub><b>曲库首页</b> · 歌曲 / 专辑 / 歌手与悬浮 Dock</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/player.png" width="300" alt="正在播放" /><br />
      <sub><b>正在播放</b> · 大封面、动态背景与播放控制</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/playlist.png" width="300" alt="我的歌单" /><br />
      <sub><b>我的歌单</b> · 九宫格歌单与曲目管理</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/lyrics.png" width="300" alt="歌词" /><br />
      <sub><b>歌词</b> · 本地 LRC 与内嵌歌词</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/screenshots/equalizer.png" width="300" alt="均衡器" /><br />
      <sub><b>均衡器</b> · 多段调节与预设</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/screenshots/settings.png" width="300" alt="设置" /><br />
      <sub><b>设置</b> · 外观、曲库与关于</sub>
    </td>
  </tr>
</table>

## ✨ 功能特性

- **本地曲库**：通过 MediaStore 扫描本地音乐，也支持通过 SAF 选择文件夹或单个文件添加；自动跳过隐藏文件，按扩展名识别常见音频格式，按路径原地更新以保留曲目 ID。
- **智能过滤**：首次扫描和添加时自动过滤录音、语音、通话录音、铃声等非音乐文件，以及无标签的弱信息短音频；普通音乐与 `MicroMsg/Download` 不会被误伤。
- **播放体验**：基于 `just_audio` + `audio_service`，支持后台播放、通知栏控制、锁屏媒体控制与系统媒体卡片；支持顺序播放、列表循环、单曲循环与随机播放。
- **队列与续播**：保存播放队列、当前曲目、播放模式与进度，下次启动自动恢复并定位到上次进度（不自动播放）；支持睡眠定时器。
- **完整元信息**：读取并展示专辑歌手、流派、年份、曲目号、碟号、作曲、比特率、采样率、内嵌歌词、备注与内嵌封面；支持按标题、歌手、专辑、流派、年份、作曲、文件名搜索与排序。
- **我的歌单**：支持新建、重命名、删除、添加/移除曲目、批量管理；添加曲目时提示该歌曲已加入哪些歌单，不限制勾选；支持搜索与格式筛选。
- **最近播放与个人数据**：记录最近播放历史；支持喜欢（红心）、5 星评分与书签续播。
- **歌词**：支持同名 `.lrc` 本地歌词与内嵌歌词，自动解析多时间戳、偏移与编码，滚动高亮当前行，点击歌词行可跳转进度。
- **均衡器**：基于系统 AudioFx 展示设备频段，提供 8 个内置预设与自定义预设，支持 BassBoost 低音增强与 PresetReverb 混响。
- **外观**：深色 / 浅色 / 跟随系统三种主题，5 种强调色预设；正在播放页使用大封面、模糊封面背景或强调色渐变。
- **自动维护**：启动时校验曲库文件是否仍存在，自动移除源文件已删除的曲目，并级联清理我的歌单、最近播放与保存队列。
- **应用内更新**：启动后静默检查 GitHub Releases 新版本，也可在「设置 → 关于 → 检查更新」手动检查；按设备 ABI 自动选择对应 APK，支持下载进度、取消/重试与系统安装器。

## 📦 下载安装

前往 [GitHub Releases](https://github.com/wadv-code/wplayer/releases/latest) 下载最新版本 APK：

| 架构 | 适用设备 | 说明 |
| --- | --- | --- |
| `arm64-v8a` | 大多数现代 Android 手机 | 推荐下载 |
| `armeabi-v7a` | 较老的 32 位 Android 设备 | 兼容旧设备 |
| `x86_64` | Android 模拟器 / 测试 | 模拟器与测试设备 |

- 最低系统版本：**Android 7.0（API 24）**
- 首次启动后按提示授予音频读取权限，应用会自动扫描本地音乐
- 应用内更新同样从 GitHub Releases 获取，无需自建更新服务器

> **关于签名**：正式发布版本使用项目维护者的 release keystore 签名。后续版本请直接覆盖安装，不要卸载，以免丢失本地曲库、歌单与播放记录。

## 🛠 从源码构建

### 环境要求

- Flutter 3.x（Dart SDK `^3.14.0`）
- JDK 17
- Android SDK（`compileSdk 37`，`minSdk 24`）

### 快速开始

```powershell
# 1. 准备 SQLite 预编译库（离线环境需要）
powershell -ExecutionPolicy Bypass -File tool/prepare_sqlite_assets.ps1

# 2. 安装依赖
flutter pub get

# 3. 静态检查与测试
flutter analyze
flutter test

# 4. 调试构建
flutter build apk --debug
```

### Release 构建

```powershell
# 默认按 ABI 拆分构建 arm64-v8a / armeabi-v7a / x86_64
powershell -ExecutionPolicy Bypass -File tool/build_release.ps1

# 仅构建 arm64-v8a 单包
powershell -ExecutionPolicy Bypass -File tool/build_release.ps1 -SingleArm64
```

更多构建、混淆符号表与设计细节见 [docs/analysis/design.md](docs/analysis/design.md)。

### 发布与 OTA 更新

> **开发约束**：未经维护者明确要求，禁止执行构建、打包、提交推送或 GitHub Release 发布操作，详见 [CONTRIBUTING.md](CONTRIBUTING.md)。

- 本地一键发布（递增版本、构建全架构 release、生成 `updates/` 产物）：

  ```powershell
  powershell -ExecutionPolicy Bypass -File tool/release.ps1
  # 参数：-Bump patch|minor|major|none（默认 patch）、-Version 1.2.0、-Notes "..."、-Force、-DryRun
  # 加 -Publish：要求工作区干净，提交版本变更并推送标签到 GitHub
  ```

- 双击 `打包发布.bat` 会先选择：`1` 本地打包 / `2` 发布到 GitHub / `0` 退出。

- 推送 `v*` 标签触发 [`.github/workflows/release.yml`](.github/workflows/release.yml)：
  校验版本 → 运行测试 → 构建全架构 APK → 生成 `version.json` → 创建 GitHub Release 并上传全部资产。
- 更新清单默认地址：`https://github.com/wadv-code/wplayer/releases/latest/download/version.json`
  - 设置页「更新」可开启/关闭代理（默认关闭），并编辑代理地址（默认 `https://edgeone.gh-proxy.org/`）
  - 开启代理后，客户端内部在检查更新和下载 APK 时将 GitHub 地址改写为「代理地址 + GitHub 原地址」，失败时回退 GitHub 直连；关闭时直接连接 GitHub
  - `version.json` 中仍保存原始 GitHub 直链，不写入代理地址
  - `version.json` 包含 `versionCode / versionName / url / urls / notes / force`
  - `urls` 按 `arm64-v8a / armeabi-v7a / x86_64` 提供下载地址，客户端按设备 ABI 选择并回退 `url`
  - 可通过 `--dart-define=UPDATE_MANIFEST_URL=...` 覆盖清单地址
- GitHub Actions 发布需要配置 Secrets：`ANDROID_KEYSTORE_BASE64`、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD`。
- 使用 release keystore 后，已安装的 debug 签名包需要先卸载一次；后续所有 OTA 版本必须使用同一把 release keystore 签名。

## 🧱 技术栈

| 领域 | 方案 |
| --- | --- |
| UI / 状态管理 | Flutter · Riverpod |
| 本地存储 | drift / SQLite |
| 音频播放 | just_audio · audio_service |
| 元数据 / 封面 | audio_metadata_reader · MediaMetadataRetriever |
| 文件访问 | MediaStore · Storage Access Framework（SAF） |
| 网络与更新 | dio · package_info_plus · open_filex |
| 原生能力 | Kotlin MethodChannel（MediaStore / SAF / AudioFx / 文件操作） |

## 📁 项目结构

```text
wplayer/
├─ lib/
│  ├─ core/            # 主题、常量与通用工具
│  ├─ data/            # 数据库、仓库、扫描器、更新服务
│  ├─ domain/          # 领域模型（Track / PlayMode 等）
│  ├─ services/        # 播放、均衡器、文件、歌词等平台能力
│  ├─ state/           # Riverpod providers / notifiers
│  └─ ui/              # 页面与通用组件
├─ android/            # Android 原生壳与 MethodChannel 实现
├─ assets/             # 品牌图标与素材
├─ docs/
│  ├─ analysis/        # 架构、播放链路、性能与构建设计文档
│  └─ screenshots/     # 界面截图
├─ test/               # 单元测试与 Widget 测试
├─ tool/               # 构建、SQLite 资源准备与发布脚本
└─ .github/workflows/  # GitHub Actions 发布工作流
```

## ❓ 常见问题

**为什么桌面名称是「知音阁」，应用内是「wPlayer」？**  
`AndroidManifest.xml` 中 `android:label` 为「知音阁」，作为启动器显示名称；应用内标题、关于弹窗与项目名保持 `wPlayer`。

**为什么包名是 `io.github.wadvcode.wplayer`？**  
`applicationId`、`namespace` 与代码包统一为 `io.github.wadvcode.wplayer`。修改包名会被系统视为全新应用安装。

**会收集或上传我的数据吗？**  
不会。曲库、歌单、播放记录与设置全部保存在本机 SQLite 数据库；联网仅用于从 GitHub Releases 检查更新与下载安装包。

**支持 iOS / 桌面端吗？**  
目前仅支持 Android（`minSdk 24`）。

## 🤝 参与贡献

欢迎提交 Issue、改进代码或完善文档！提交前请阅读 [CONTRIBUTING.md](CONTRIBUTING.md) 与 [行为准则](CODE_OF_CONDUCT.md)。

1. Fork 本仓库
2. 创建特性分支：`git checkout -b feature/your-feature`
3. 提交改动并确保 `flutter analyze` 与 `flutter test` 通过
4. 发起 Pull Request

## 📄 许可证

本项目采用 [MIT License](LICENSE) 开源。

## 🙏 致谢

感谢以下开源项目与社区：

- [Flutter](https://flutter.dev) / [Dart](https://dart.dev)
- [just_audio](https://pub.dev/packages/just_audio) / [audio_service](https://pub.dev/packages/audio_service)
- [drift](https://pub.dev/packages/drift) / [Riverpod](https://pub.dev/packages/flutter_riverpod)
- [dio](https://pub.dev/packages/dio) / [open_filex](https://pub.dev/packages/open_filex)
- 以及所有为本地音乐播放器生态做出贡献的开源作者

---

<div align="center">
  <sub>如果这个项目对你有帮助，欢迎点一个 ⭐ Star 支持一下</sub>
</div>
