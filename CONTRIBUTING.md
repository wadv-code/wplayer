# 参与贡献

感谢你愿意为 **wPlayer · 知音阁** 做出贡献！无论是报告问题、提出建议、改进代码还是完善文档，都非常欢迎。

## 构建与发布约束（必须遵守）

> **未经维护者明确指令，禁止执行任何构建或发布操作。**

- **禁止构建/打包**：不要执行 `flutter build ...`、`tool/build_release.ps1`、`build_apk.cmd`、`打包发布.bat`、`tool/release.ps1`（包括本地打包）等构建或打包命令。
- **禁止发布/推送 GitHub**：不要执行 `git commit`、`git push`、创建或推送标签、`tool/release.ps1 -Publish`、触发 GitHub Actions 或 `gh release create` 等操作。
- 只有维护者明确要求“构建 / 打包 / 发布 / 推送”时，才执行对应操作；日常开发仅修改代码，并可用 `flutter analyze`、`flutter test` 做本地验证。

## 开发环境

- Flutter 3.x（Dart SDK `^3.14.0`）
- JDK 17
- Android SDK（`compileSdk 37`，`minSdk 24`）

首次克隆后准备 SQLite 预编译库：

```powershell
powershell -ExecutionPolicy Bypass -File tool/prepare_sqlite_assets.ps1
flutter pub get
```

## 提交前检查

请确保以下命令全部通过：

```powershell
flutter analyze
flutter test
```

如果改动涉及原生代码、数据库结构、构建脚本或发布流程，请同时在真机/模拟器上进行验证，并在 PR 中说明测试环境与结果。

## 代码规范

- 保持现有目录结构与命名风格，优先复用已有组件、Provider 与仓库方法。
- 遵循 `analysis_options.yaml` 的 lint 规则，避免新增 warning 与 error。
- 修改用户可见文案时保持中文文案风格一致；歌单相关统一使用「我的歌单」。
- 不提交任何密钥、keystore、`key.properties`、本地配置或个人服务器信息。
- 新增功能请补充对应单元测试或 Widget 测试；修复 Bug 时尽量先补回归测试。

## 分支与提交

1. Fork 本仓库并从 `main` 创建分支：
   ```bash
   git checkout -b feature/your-feature
   ```
2. 提交信息尽量清晰描述改动，例如：
   - `feat: 支持 ...`
   - `fix: 修复 ...`
   - `docs: 更新 ...`
3. 发起 Pull Request，说明改动内容、关联 Issue 与验证方式。

## 报告问题

提交 Issue 时请尽量包含：

- 应用版本（设置页 → 关于）
- 设备型号、Android 版本与 ABI
- 复现步骤与期望结果
- 日志、截图或录屏（如适用）

请不要在 Issue 中粘贴个人隐私、真实文件路径中的敏感信息或任何密钥。

## 行为准则

请保持友善、尊重与建设性沟通，共同维护一个开放、包容的社区环境。

## 许可证

提交贡献即表示你同意以本项目的 [MIT License](LICENSE) 授权你的贡献。
