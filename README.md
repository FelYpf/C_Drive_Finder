# C 盘清理扫描（独立版）

不依赖 DeepSeek Harness，只用 Windows 自带的 PowerShell 扫描 C 盘上常见的可清理位置，并生成一份 HTML 报告。只读扫描，不会删除、移动或修改任何文件。

## 直接双击

双击 **`Scan-CDrive.cmd`**：扫描完成后自动用浏览器打开报告。

默认报告路径：`%USERPROFILE%\Documents\C盘清理报告.html`

## 命令行用法

在 PowerShell 中：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Scan-CDrive.ps1" -Open
```

常用参数：

| 参数 | 作用 |
| --- | --- |
| `-Open` | 扫描后打开 HTML 报告 |
| `-NoHtml` | 只在控制台输出，不写报告 |
| `-Detailed` | 控制台同时列出每类最大的文件 |
| `-TopFiles 10` | 每类保留的最大文件数（默认 5） |
| `-ReportPath "D:\报告.html"` | 自定义报告路径 |
| `-ExtraPath "D:\cache"` | 额外扫描一个目录或文件，可重复 |
| `-SecondsPerCategory 30` | 单个类别的时间上限（默认 15 秒） |

示例：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Scan-CDrive.ps1" `
  -NoHtml -Detailed -ExtraPath "D:\MyCache"
```

## 用任务计划程序定期扫描

1. 建议先把整个 `cdisk-scan-standalone` 文件夹复制到固定位置，例如 `C:\Tools\CdiskScan`。
2. 打开“任务计划程序”（`taskschd.msc`）→ **创建基本任务**。
3. 触发器选 **每天**，设置时间。
4. 操作选 **启动程序**：
   - 程序：`powershell.exe`
   - 参数：`-NoProfile -ExecutionPolicy Bypass -File "C:\Tools\CdiskScan\Scan-CDrive.ps1" -ReportPath "C:\Tools\CdiskScan\C盘清理报告.html"`
5. 完成后，每天会覆盖生成报告；需要时手动打开该 HTML。

也可以用管理员终端一次创建（把路径和时间换成自己的）：

```bat
schtasks /Create /TN "C盘清理扫描" /SC DAILY /ST 09:00 ^
 /TR "powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"C:\Tools\CdiskScan\Scan-CDrive.ps1\" -ReportPath \"C:\Tools\CdiskScan\C盘清理报告.html\"" /F
```

## 扫描范围

- 用户临时文件、Windows 临时文件
- Windows 更新缓存、传递优化缓存
- 预读文件、缩略图/图标缓存
- Windows 错误报告、崩溃转储
- 回收站、`Windows.old`、CBS/DISM 日志
- Chrome / Edge 缓存
- npm / pnpm / Yarn / pip 缓存

刻意排除 `WinSxS`、Windows Installer、页面文件等高风险位置。

## 注意

- 无权限的目录会标注“无权限”，需要管理员身份的终端才能统计。以管理员身份运行可获得更完整的统计。
- 超大目录超过时间上限会标注“部分统计”。
- 清理前请确认内容；本工具只负责找出来。
- 用任务计划程序时建议勾选“只在用户登录时运行”，否则用户目录和默认报告路径可能不可用。
