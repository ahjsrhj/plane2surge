# Plane2Surge

Plane2Surge 是一款原生 macOS SwiftUI 应用，用于将机场订阅整理、筛选并转换为 Surge 配置。应用无 Electron 等运行时依赖，发布体积约 4 MB，面向本地配置管理场景。

## 核心特性

- 原生 SwiftUI 界面，轻量、低占用，支持 macOS 14 及以上版本。
- 支持多订阅来源，解析 Base64 节点 URI、Clash YAML 及常见代理协议。
- 自动识别国家/地区并添加 Emoji，支持正则规则链（捕获组与 `{groupName}` 等占位符）与 JS 脚本两种节点命名模式（使用 macOS 原生 JavaScriptCore，无需额外依赖）。
- 支持包含/排除关键字过滤，以及正则表达式过滤。
- 支持自定义国家/地区优先级、订阅顺序和自然名称排序。
- 生成前提供完整预览与逐行 Diff，可检查节点变化、过滤结果和跳过项。
- 写入前可调用 `surge-cli --check` 校验配置，原子替换目标文件、保留历史备份，并在成功后自动 reload Surge。
- 所有设置保存在本机，不包含账号系统、遥测或分析 SDK。

## 本地开发

环境要求：macOS 14+、Swift 6 工具链（Xcode 16 或兼容的 Command Line Tools）。

```bash
# 运行全部测试
swift test

# 直接启动应用
swift run Plane2SurgeApp
```

## 自动发布

仓库通过 GitHub Actions 在 `macos-15` Runner 上构建 Apple Silicon（`arm64`）产物。推送语义化版本 Tag 后，会依次运行测试、构建并签名 `.app`、打包 `.zip` 与 `.dmg`、生成 `SHA256SUMS.txt`，最后创建对应的 GitHub Release：

```bash
git tag v0.1.0
git push origin v0.1.0
```

未配置 Developer ID 签名与公证 Secrets 时，工作流使用 ad-hoc 签名。若 macOS 首次打开应用时被 Gatekeeper 拦截，可移除下载隔离属性：

```bash
xattr -dr com.apple.quarantine /Applications/Plane2Surge.app
```
