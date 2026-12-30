# 更新日志

本项目的重要变更记录在此文件中，版本号遵循 [Semantic Versioning](https://semver.org/)。

## [1.0.0] - 2026-12-30

首个公开版本。

### 新增

- 本地曲库：MediaStore 扫描、SAF 文件夹/文件添加、完整元信息与封面读取、搜索/筛选/排序
- 智能过滤录音、语音、通话录音、铃声与弱标签短音频
- 高品质本地播放：后台播放、通知栏与锁屏媒体控制、系统媒体卡片、播放队列持久化与续播
- 我的歌单、最近播放、喜欢、5 星评分与书签续播
- 本地 `.lrc` 与内嵌歌词解析、滚动高亮与点击跳转
- AudioFx 均衡器、预设、BassBoost 与 PresetReverb
- 深色/浅色/跟随系统主题与 5 种强调色
- 启动时校验曲库文件，自动移除失效曲目并级联清理歌单、最近播放与队列
- 应用内 OTA 更新：GitHub Releases 检查更新、按设备 ABI 选择安装包、下载进度与系统安装器
- GitHub Actions 自动构建并发布全架构 Release

### 构建与发布

- 支持 `tool/build_release.ps1` 按 ABI 拆分构建
- 支持 `tool/release.ps1` 本地递增版本并生成发布产物
- 推送 `v*` 标签自动触发 GitHub Release 发布工作流

[1.0.0]: https://github.com/wadv-code/wplayer/releases/tag/v1.0.0
