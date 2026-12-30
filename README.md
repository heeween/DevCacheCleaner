# DevCache Cleaner

> 一款原生 macOS 开发者缓存清理与大文件管理工具。
>
> A native macOS utility for cleaning developer caches and finding large files.

[中文](#中文) · [English](#english)

## 中文

### 功能

- **开发缓存**：分析 Xcode、Android Studio、Gradle、npm、Yarn、pnpm 和模拟器缓存。
- **大文件**：扫描达到大小阈值的普通文件，阈值可设为 100 MB 到 100 GB。结果按大小排序，显示路径、类型和修改时间。支持单选或多选删除，也可在访达中定位。
- **Full Cleanup**：检查工具版本和项目依赖，审核后再执行清理或变更项目工具版本。
- **AI 分析**：双击单项或多选批量分析开发缓存和大文件。使用兼容 OpenAI 的模型，不上传文件内容。建议以简体中文显示，移到废纸篓的命令可查看和一键复制。

开发缓存、大文件和 AI 设置各有独立页面。

### 完整清理（Full Cleanup）

1. **Scan Mac** 扫描已挂载的本地卷。用 **Scan coverage** 查看扫描范围和无法读取的位置。
2. 选择要清理的项目。如需调整项目工具版本，用 **Change project tool**。
3. 点 **Review** 查看计划。已知依赖须先解除并通过验证。用途未知的项目默认不勾选。
4. 应用计划后，报告会列出各步骤的结果，并分别估算移到废纸篓和永久删除的大小。

<details>
<summary>扫描范围、支持的工具和清理限制</summary>

**扫描范围**

- 查找 Gradle、Flutter 和 Playwright 项目文件。**Scan coverage** 列出扫描根目录、跳过的目录类型和无法读取的位置。结果和配置数据留在本机。
- 清理项目包括 Android SDK 软件包、过时的 VS Code 扩展、Chromium 构建、Playwright for Go 驱动、各站点的 Chrome Cache Storage、应用支持文件夹、应用、受支持的旧版启动辅助程序和废纸篓项目。

**支持的项目工具**

- FVM 检测到的 Flutter 版本、项目的 Gradle JDK，以及可编辑的 Android NDK 声明（直接指定版本或继承 Flutter 设置）。
- 独立 pnpm 项目中直接声明为开发依赖的 Playwright。
- 验证可能运行项目的 Gradle Wrapper 或包管理器。系统级默认设置和随附的 Java 会保留。

**清理限制**

- 清理 Chrome Cache Storage 前先退出 Chrome。Cookie、登录状态和其他站点存储会保留，离线资源需要重新下载。
- 卸载应用时，仅将应用程序包移到废纸篓。数据和辅助程序需另选。部分启动辅助程序可能需要管理员授权或重启。无法识别的应用支持文件夹和启动项可供查看。
- Android 虚拟设备的注册项可单独移到废纸篓，本地数据会保留。
- 执行前会复查目标和依赖。目标变化或出现新依赖时，相应步骤会跳过，须重新扫描和审核。某一步失败后，独立步骤仍可继续。用途未知但可移除的项目须手动选择。

</details>

### 安全机制

- **移到废纸篓**：删除选中的大文件或清理缓存后，项目会直接移到 macOS 废纸篓，永久删除前可恢复。缓存标为“可安全清理”或“需要确认”，清理前请检查所选项目。
- **永久删除**：用 **Rescan Mac** 重新扫描，再选择当前用户废纸篓中的顶层项目。此操作无法撤销，须单独确认。选 **Apply without deleting** 可执行其余符合条件的步骤。
- **大文件扫描**：跳过受保护的系统路径、根目录下的 Applications 文件夹和 Time Machine 的专用挂载路径。

### AI 配置

默认使用 OpenRouter 免费模型路由：

- Base URL：`https://openrouter.ai/api/v1`
- 模型：`openrouter/free`

在应用的 **AI 设置** 页面填写 API Key，并测试模型连接。密钥只保存在本机 macOS 用户设置中。公开仓库提供配置模板 [AIConfiguration.example.json](AIConfiguration.example.json)，请勿将真实密钥放入源码、安装包或 Release。

### 界面截图

![完整清理工作区](Assets/screenshots/full-cleanup.png)

<details>
<summary>更多截图</summary>

![开发缓存清理](Assets/screenshots/developer-caches.png)

![大文件扫描](Assets/screenshots/large-files.png)

![大文件 AI 分析结果](Assets/screenshots/ai-analysis.png)

</details>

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

### 许可证

MIT License，详见 [LICENSE](LICENSE)。

## English

### Features

- **Developer caches.** Analyze Xcode, Android Studio, Gradle, npm, Yarn, pnpm, and simulator caches.
- **Large files.** Find regular files that meet a size threshold you set from 100 MB to 100 GB. Sort by size, check paths, types, and modification dates, delete one or more items, or reveal them in Finder.
- **Full Cleanup.** Check tool versions and project dependencies before approving cleanup or changes to project tools.
- **AI analysis.** Double-click an item or select several caches or large files to analyze. The OpenAI-compatible model receives no file contents. It gives advice in Simplified Chinese and a command you can review and copy in one click to move the item to Trash.

Developer caches, large files, and AI settings have their own workspaces.

### Full Cleanup

1. Choose **Scan Mac** to scan mounted local volumes. Open **Scan coverage** to see the scan scope and unreadable locations.
2. Select items to clean up. Use **Change project tool** to switch a project's tool version.
3. Choose **Review** to check the plan. Known dependencies must be resolved and verified first. Items with unknown usage start unselected.
4. Apply the plan. The report shows the result of each step and separate size estimates for items moved to Trash and items permanently deleted.

<details>
<summary>Scan scope, supported tools, and cleanup limits</summary>

**Scan scope**

- The scan looks for Gradle, Flutter, and Playwright project files. **Scan coverage** lists scan roots, skipped folder types, and unreadable locations. Results and configuration data stay on the Mac.
- The scan lists Android SDK packages, obsolete VS Code extensions, Chromium builds, Playwright for Go drivers, Chrome Cache Storage by site, app support folders, apps, supported legacy startup helpers, and Trash items.

**Supported project tools**

- Flutter versions detected by FVM, project Gradle JDKs, and editable Android NDK declarations with an explicit version or one inherited from Flutter.
- Playwright declared as a direct dev dependency in a standalone pnpm project.
- Verification can run the project's Gradle wrapper or package manager. System-wide defaults and bundled Java stay in place.

**Cleanup limits**

- Quit Chrome before clearing Chrome Cache Storage. Cookies, sign-ins, and other site storage stay intact. Offline resources will need to download again.
- Uninstalling an app moves its bundle to Trash. Select data and helpers separately. Some startup helpers may require administrator approval or a restart. Unrecognized app support folders and startup items are available for inspection.
- You can move an Android virtual device registration to Trash and keep its local data.
- Full Cleanup rechecks targets and dependencies before applying the plan. If a target changed or a new dependency appeared, scan and review the skipped step again. Independent steps can continue after a failure. Select removable items with unknown usage yourself.

</details>

### Safety

- **Move to Trash.** Deleting selected large files or cleaning caches moves those items straight to the macOS Trash. You can restore them before permanent deletion. Check your selection when cleaning caches marked safe or requiring confirmation.
- **Permanent deletion.** Choose **Rescan Mac**, then select items directly inside the current user's Trash. Permanent deletion requires separate confirmation and cannot be undone. Choose **Apply without deleting** to run the other eligible steps.
- **Large-file scanning.** The scan skips protected system paths, the top-level Applications folder, and the dedicated Time Machine mount path.

### AI configuration

By default, the app uses OpenRouter's free-model router.

- Base URL: `https://openrouter.ai/api/v1`
- Model: `openrouter/free`

Enter your API key and test the model connection in **AI Settings**. The app stores the key only in local macOS user settings. The public repository includes a configuration template at [AIConfiguration.example.json](AIConfiguration.example.json). Keep real API keys out of source code, packages, and releases.

### Screenshots

![Full Cleanup workspace](Assets/screenshots/full-cleanup.png)

<details>
<summary>More screenshots</summary>

![Developer cache cleanup](Assets/screenshots/developer-caches.png)

![Large file scanning](Assets/screenshots/large-files.png)

![AI analysis results for a large file](Assets/screenshots/ai-analysis.png)

</details>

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

### License

MIT License. See [LICENSE](LICENSE).
