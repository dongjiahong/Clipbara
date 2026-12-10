<p align="center">
  <img src="Clipbara/Resources/Assets.xcassets/AppIcon.appiconset/256.png" width="128" height="128" alt="Clipbara icon">
</p>

<h1 align="center">Clipbara</h1>

<p align="center">
  一款小巧、原生、专注纯复制粘贴体验的 macOS 剪贴板管理工具——内置事件驱动省电监听、大对象磁盘卸载（Blob Offloading）、OOM 内存防护与全局快捷键自愈机制。
</p>

<p align="center">
  <a href="README.md">English</a>
</p>

## 核心特性

- **纯粹轻量**：聚焦剪贴板历史、Pinboard 固定分组、Quick Look 预览与顺序粘贴队列（Clip Queue），不含 AI、OCR 等冗余后台功能。
- **事件驱动 + 自适应省电监听**：
  - 结合应用切换（`didActivateApplicationNotification`）与唤起面板前的即时检查，确保复制后秒级可见。
  - 息屏、系统休眠、锁屏期间**完全暂停轮询（0 唤醒）**，唤醒或解锁后自动恢复并补采。
  - 使用带 `leeway` 合并容差的单次 `DispatchSourceTimer`，按用户空闲时长自动退避：`0.5s`（活跃）→ `1s` → `3s` → `8s`（深度闲置）；低电量模式或机身过热时自动加倍间隔（上限 `10s`）。
- **外部 Blob 磁盘卸载（`BlobStore`）**：
  - 体积 `>= 64 KB` 的图片与富文本以原子方式卸载到本地磁盘，保持 SwiftData 数据库轻巧。
  - 卡片列表仅读取缓存字节数（`displayByteCount`），渲染列表时不触发大对象磁盘加载；仅在粘贴、拖拽、预览、导出时按需读取。
  - 完整适配 `⌘Z` 撤销栈生命周期与启动后孤儿 Blob 清理。
- **OOM 防护与低内存图片管线**：
  - 优先捕获 `.png` / `.jpeg` 压缩格式而非未压缩 `.tiff`（对大于 `1 MB` 的 `.tiff` 自动使用 `ImageIO` 转码为 PNG）。
  - 强制捕获体积上限（图片 `32 MB`、文本/HTML/RTF `5 MB`），防止误复制超大素材导致内存飙升。
  - 缩略图采用 `CGImageSourceCreateThumbnailAtIndex` 直接降采样，接入系统内存压力监控（`MemoryPressureMonitor`）及面板隐藏 60 秒后自动释放缩略图缓存。
- **全局快捷键自愈（`HotkeyHealthMonitor`）**：
  - 纯通知驱动监听中英文输入法切换（`kTISNotifySelectedKeyboardInputSourceChanged`）、系统休眠唤醒、锁屏解锁与外接屏变化，防抖后自动重绑 Carbon 全局快捷键，解决 `Cmd+Shift+V` 偶发无法唤醒的问题。
  - 加固 `PanelController` 隐藏动画超时兜底与窗口状态失步自愈。

## 默认快捷键

| 快捷键 | 功能 |
| --- | --- |
| `Cmd + Shift + V` | 打开 / 关闭剪贴板面板 |
| `Enter` | 粘贴选中项 |
| `Shift + Enter` | 纯文本粘贴（或反转格式设置） |
| `Space` | Quick Look 预览 |
| `← / →` | 左右切换卡片 |
| `Cmd + 1–9` | 在历史与 Pinboard 标签间快速切换 |
| `Cmd + E` | 编辑纯文本内容 |
| `Cmd + Z` | 撤销删除或编辑 |
| `Esc` | 关闭预览 / 清空搜索 / 关闭面板 |

## 环境要求

- macOS 14.0+
- Xcode 16+（Swift 6）
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）

## 本地构建与测试

```bash
# 1. 生成 Xcode 工程
xcodegen generate

# 2. 编译 Debug 版本
xcodebuild -project Clipbara.xcodeproj -scheme Clipbara -configuration Debug build

# 3. 运行单元测试
xcodebuild -project Clipbara.xcodeproj -scheme ClipbaraTests -configuration Debug test
```

## 许可证

本项目遵循 GNU General Public License v3.0，详见 [LICENSE](LICENSE)。
