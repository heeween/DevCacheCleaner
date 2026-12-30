# DevCache Cleaner

> 一款原生 macOS 开发者缓存清理与大文件管理工具。
>
> A native macOS utility for cleaning developer caches and finding large files.

[中文](#中文) · [English](#english)

## 中文

DevCache Cleaner 通过清理开发工具缓存和大文件来释放磁盘空间。

### 功能

- 分析 Xcode、Android Studio、Gradle、npm、Yarn、pnpm 和模拟器缓存。
- 在 **Full Cleanup**（完整清理）中检查项目依赖和旧工具版本，选择要清理的项目或要更改的项目工具版本，再审核计划。
- 在可访问的磁盘位置扫描普通文件，大小阈值可设为 100 MB 到 100 GB。
- 按大小排序，并显示路径、类型和最后修改时间。
- 可删除单个项目或批量删除选中的项目，也可在访达中定位文件。
- 扫描大文件时跳过受保护的系统路径、根目录下的 Applications 文件夹和 Time Machine 的专用挂载路径。
- 开发缓存、大文件和 AI 设置分别使用独立页面。
- 使用 OpenAI-compatible 大模型分析大文件和开发缓存，不上传文件内容。双击可分析单个项目，多选可批量分析。
- AI 分析会用简体中文给出谨慎的删除建议，也会提供可检查并一键复制的移到废纸篓命令。
- 在 **AI 设置** 页面可测试模型连接。

### 完整清理（Full Cleanup）

点击 **Scan Mac**，查找已安装的 Android SDK 软件包、过时的 VS Code 扩展、Chromium 构建、Playwright for Go 驱动、各站点的 Chrome Cache Storage、应用支持文件夹、应用、受支持的旧版启动辅助程序和废纸篓项目。扫描会在已挂载的本地卷上查找 Gradle、Flutter 和 Playwright 项目文件。点击 **Scan coverage** 可查看扫描根目录、跳过的目录类型和无法读取的位置。扫描结果和配置数据保存在本机。

选好要清理的项目。如需更改项目工具版本，点击 **Change project tool**。点击 **Review** 审核计划。若已知依赖仍在使用目标，须先完成并验证解除该依赖所需的工具变更或移除操作。用途未知的项目默认不勾选，可移除的项目需要手动勾选才会移到废纸篓。无法识别的应用支持文件夹和启动项可供查看。

清理站点的 Chrome Cache Storage 前须退出 Chrome。清理后，Cookie、登录状态和其他站点存储会保留，离线资源需要重新下载。移除某些启动辅助程序可能需要 macOS 管理员授权或重启。卸载应用只会将应用程序包移到废纸篓，本地数据和辅助程序需另行选择。

项目工具变更支持检测到的 FVM Flutter 版本、可编辑的 Android NDK 版本声明（直接指定版本号或继承 Flutter 设置）、项目使用的 Gradle JDK，以及直接将 Playwright 列为开发依赖的独立 pnpm 项目。验证时可能会运行所选项目的 Gradle Wrapper 或包管理器。系统级默认设置和随附的 Java 会保留。Android 虚拟设备的注册项可单独移到废纸篓，设备的本地数据会保留。

应用计划前会重新检查目标和依赖。若目标在审核后发生变化，或出现新的依赖，相应步骤会跳过，需要重新扫描和审核。某一步失败后，其他独立步骤仍可继续。清理报告显示各步骤的结果，并分别列出移到废纸篓的项目大小和永久删除的项目大小。两项大小都基于扫描估算。若要在应用内释放废纸篓占用的空间，点击 **Rescan Mac**，再选择要永久删除的项目。

### AI 配置

默认使用 OpenRouter 免费模型路由：

- Base URL：`https://openrouter.ai/api/v1`
- 模型：`openrouter/free`

在应用的 **AI 设置** 页面填写 API Key。密钥只保存在本机 macOS 用户设置中。公开仓库提供配置模板 [AIConfiguration.example.json](AIConfiguration.example.json)，请勿将真实密钥放入源码、安装包或 Release。

### 界面截图

![完整清理工作区](Assets/screenshots/full-cleanup.png)

![开发缓存清理](Assets/screenshots/developer-caches.png)

![大文件扫描](Assets/screenshots/large-files.png)

![大文件 AI 分析结果](Assets/screenshots/ai-analysis.png)

### 系统要求

- macOS 13.0 或更高版本
- Swift 5.9 或更高版本

### 构建

```bash
swift build -c release
```

运行以下命令构建 macOS 安装包。

```bash
./scripts/package-local.sh
```

安装包会生成在 `dist/DevCacheCleaner.pkg`。

### 运行

```bash
swift run DevCacheCleanerApp
```

如需扩大扫描范围，请在 **系统设置 → 隐私与安全性 → 完全磁盘访问权限** 中授权本应用。macOS 仍可能跳过当前用户无法访问的位置。

### 安全机制

- 普通清理会将文件移到 macOS 废纸篓，永久删除前可恢复。
- 点击删除选中的大文件或清理缓存后，应用直接将相应项目移到废纸篓。
- 应用将缓存项目标为“可安全清理”或“需要确认”。清理选中的缓存时，请先检查所选项目。
- **Full Cleanup** 仅能永久删除明确选中的当前用户废纸篓顶层项目。此操作无法撤销，须单独确认。也可在确认框选 **Apply without deleting**，执行计划中其余符合条件的步骤。

### 许可证

MIT License，详见 [LICENSE](LICENSE)。

## English

DevCache Cleaner shows how much disk space common development caches and large files use. You can free up space by removing the items you select.

### Features

- Analyze Xcode, Android Studio, Gradle, npm, Yarn, pnpm, and simulator caches.
- In **Full Cleanup**, check project dependencies and older tool versions, then review the cleanup items and project tool changes you select.
- Scan accessible disk locations for regular files using a size threshold you can set from 100 MB to 100 GB.
- Sort results by size and inspect path, type, and modification date.
- Delete items one at a time or in batches.
- Reveal files in Finder.
- Skip protected system paths, the top-level Applications folder, and the dedicated Time Machine mount path during large-file scans.
- Separate developer-cache, large-file, and AI settings workspaces.
- Double-click a large file or developer-cache entry to analyze it, or select several for batch analysis. The app uses an OpenAI-compatible model without uploading file contents.
- AI analysis gives a cautious deletion recommendation in Simplified Chinese and a command you can review and copy in one click to move the item to Trash.
- Test the configured AI endpoint in **AI Settings**.

### Full Cleanup

Choose **Scan Mac** to find installed Android SDK packages, obsolete VS Code extensions, Chromium builds, Playwright for Go drivers, Chrome Cache Storage by site, app support folders, apps, supported legacy startup helpers, and Trash items. The scan searches mounted local volumes for Gradle, Flutter, and Playwright project files. **Scan coverage** shows scan roots, which types of folders the scan skips, and unreadable locations. Scan results and configuration data stay on the Mac.

Select items to clean up. To change a project tool version, choose **Change project tool**. Then choose **Review** to check the plan. If a known dependency still uses an item, removal waits until the tool change or removal that resolves the dependency passes verification. Items with unknown usage start unselected. If an item can be removed, select it yourself to move it to Trash. You can inspect unrecognized app support folders and startup items.

Quit Chrome before clearing a site's Chrome Cache Storage. Cookies, sign-ins, and other site storage stay intact. Offline resources will need to download again. Removing some startup helpers may require macOS administrator approval or a restart. Uninstalling an app moves its bundle to Trash. Select local data and helpers separately to remove them.

Project tool changes support detected FVM Flutter versions, editable literal or Flutter-inherited Android NDK declarations, project Gradle JDKs, and standalone pnpm projects with a direct Playwright dev dependency. Verification can run the selected project's Gradle wrapper or package manager. Machine-wide defaults and bundled Java are preserved. An Android virtual device registration can be moved to Trash separately from its local device data.

Full Cleanup rechecks targets and dependencies before applying the plan. If a target changed after review or new dependencies appeared, the affected step is skipped and needs another scan and review. Independent steps can continue after a failure. The cleanup report shows each step's result and lists separate size estimates for items moved to Trash and items permanently deleted. To free up space from Trash through the app, choose **Rescan Mac**, then select the items to delete permanently.

### AI configuration

By default, the app uses OpenRouter's free-model router.

- Base URL: `https://openrouter.ai/api/v1`
- Model: `openrouter/free`

Enter your API key in **AI Settings**. The app stores it only in local macOS user settings. The public repository includes a configuration template at [AIConfiguration.example.json](AIConfiguration.example.json). Keep real API keys out of source code, packages, and releases.

### Screenshots

![Full Cleanup workspace](Assets/screenshots/full-cleanup.png)

![Developer cache cleanup](Assets/screenshots/developer-caches.png)

![Large file scanning](Assets/screenshots/large-files.png)

![AI analysis results for a large file](Assets/screenshots/ai-analysis.png)

### Requirements

- macOS 13.0 or later
- Swift 5.9 or later

### Build

```bash
swift build -c release
```

Build the macOS installer package:

```bash
./scripts/package-local.sh
```

The package is written to `dist/DevCacheCleaner.pkg`.

### Run

```bash
swift run DevCacheCleanerApp
```

For broader disk access, grant the app permission in **System Settings → Privacy & Security → Full Disk Access**. macOS may still skip locations that are unavailable to the current user.

### Safety

- Regular cleanup moves files to the macOS Trash. You can restore them until they are permanently deleted.
- Deleting selected large files or cleaning caches moves the affected items straight to Trash.
- The app marks cache entries as safe or as requiring confirmation. Check your selection before cleaning selected caches.
- **Full Cleanup** can permanently delete only explicitly selected items directly in the current user's Trash. This action cannot be undone and requires separate confirmation. Choose **Apply without deleting** in the confirmation dialog to run the remaining eligible steps in the plan.

### License

MIT License. See [LICENSE](LICENSE).
