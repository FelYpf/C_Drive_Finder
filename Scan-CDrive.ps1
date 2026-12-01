<#
.SYNOPSIS
    Scans common C: drive cleanup locations without DeepSeek Harness.

.DESCRIPTION
    Read-only scanner for temporary files, caches, update leftovers, crash
    dumps, old Windows installations, and developer caches. It never deletes,
    moves, or modifies a file. Writes an HTML report by default.

.PARAMETER ReportPath
    HTML report path. Defaults to Documents\C盘清理报告.html.

.PARAMETER Open
    Open the HTML report after the scan.

.PARAMETER NoHtml
    Do not write an HTML report.

.PARAMETER Detailed
    Also print the largest files for each category in the console.

.PARAMETER TopFiles
    Number of largest files kept per category. Default 5.

.PARAMETER SecondsPerCategory
    Time cap for one category. Default 15 seconds.

.PARAMETER ExtraPath
    Additional absolute folder or file paths to measure.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Scan-CDrive.ps1 -Open

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Scan-CDrive.ps1 -NoHtml -Detailed
#>
[CmdletBinding()]
param(
    [string]$ReportPath = (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'C盘清理报告.html'),
    [switch]$Open,
    [switch]$NoHtml,
    [switch]$Detailed,
    [int]$TopFiles = 5,
    [int]$SecondsPerCategory = 15,
    [string[]]$ExtraPath = @()
)

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
$script:TopLimit = [Math]::Max(1, $TopFiles)
$script:PerCategory = [Math]::Max(2, $SecondsPerCategory)

function Format-Size {
    param([double]$Bytes)
    if ($Bytes -ge 1TB) { return ('{0:N2} TB' -f ($Bytes / 1TB)) }
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N1} KB' -f ($Bytes / 1KB)) }
    return ('{0:N0} B' -f $Bytes)
}

function Add-TopFile {
    param($State, [string]$Path, [long]$Size)
    $entry = [pscustomobject]@{ Path = $Path; Size = $Size }
    if ($State.Top.Count -lt $script:TopLimit) {
        [void]$State.Top.Add($entry)
        return
    }
    $smallest = 0
    for ($index = 1; $index -lt $State.Top.Count; $index++) {
        if ($State.Top[$index].Size -lt $State.Top[$smallest].Size) { $smallest = $index }
    }
    if ($Size -le $State.Top[$smallest].Size) { return }
    $State.Top[$smallest] = $entry
}

function Scan-Path {
    param(
        [string]$Root,
        $State,
        [datetime]$Deadline,
        [string]$IncludePattern = '',
        [string]$ExcludePattern = ''
    )

    if ([System.IO.File]::Exists($Root)) {
        try {
            $size = ([System.IO.FileInfo]$Root).Length
            $State.Bytes += $size
            $State.Count += 1
            Add-TopFile $State $Root $size
        } catch { }
        return
    }
    if (-not [System.IO.Directory]::Exists($Root)) { return }

    $stack = New-Object System.Collections.Stack
    $stack.Push($Root)
    while ($stack.Count -gt 0) {
        if ([datetime]::Now -gt $Deadline -or $State.Count -ge 200000) {
            $State.Truncated = $true
            break
        }
        $directory = [string]$stack.Pop()
        try {
            $entries = [System.IO.Directory]::EnumerateFileSystemEntries($directory)
            foreach ($entry in $entries) {
                if ([datetime]::Now -gt $Deadline -or $State.Count -ge 200000) {
                    $State.Truncated = $true
                    break
                }
                $name = [System.IO.Path]::GetFileName($entry)
                if ($ExcludePattern -and $name -match $ExcludePattern) { continue }
                try { $attributes = [System.IO.File]::GetAttributes($entry) } catch { continue }
                if (($attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                if (($attributes -band [System.IO.FileAttributes]::Directory) -ne 0) {
                    $stack.Push($entry)
                    continue
                }
                if ($IncludePattern -and $name -notmatch $IncludePattern) { continue }
                try { $size = ([System.IO.FileInfo]$entry).Length } catch { continue }
                $State.Bytes += $size
                $State.Count += 1
                Add-TopFile $State $entry $size
            }
        } catch {
            $State.Denied += 1
        }
    }
}

$categories = New-Object System.Collections.ArrayList

function Add-Category {
    param(
        [string]$Id,
        [string]$Name,
        [string]$Safety,
        [bool]$Admin,
        [string]$Description,
        [string[]]$Paths,
        [string]$IncludePattern = '',
        [string]$ExcludePattern = ''
    )
    $existing = @($Paths | Where-Object { $_ -and (Test-Path -LiteralPath $_ -ErrorAction SilentlyContinue) })
    if ($existing.Count -eq 0) { return }
    [void]$categories.Add([pscustomobject]@{
        Id = $Id
        Name = $Name
        Safety = $Safety
        Admin = $Admin
        Description = $Description
        Paths = $existing
        IncludePattern = $IncludePattern
        ExcludePattern = $ExcludePattern
    })
}

function Get-BrowserCachePaths {
    param([string]$Root)
    $paths = New-Object System.Collections.ArrayList
    if (-not [System.IO.Directory]::Exists($Root)) { return @() }
    try { $profiles = [System.IO.Directory]::GetDirectories($Root) } catch { return @() }
    foreach ($profile in $profiles) {
        $leaf = [System.IO.Path]::GetFileName($profile)
        if ($leaf -notmatch '^(Default|Profile \d+)$') { continue }
        foreach ($cache in @('Cache', 'Code Cache', 'GPUCache')) {
            $candidate = Join-Path $profile $cache
            if (Test-Path -LiteralPath $candidate -ErrorAction SilentlyContinue) {
                [void]$paths.Add($candidate)
            }
        }
    }
    return $paths.ToArray()
}

$local = $env:LOCALAPPDATA
$windows = $env:SystemRoot
$programData = $env:ProgramData
$systemRoot = $env:SystemDrive + '\'

Add-Category 'user-temp' '用户临时文件' 'safe' $false `
    '应用和安装程序留下的临时文件。关闭相关应用后大多可以删除。' `
    @((Join-Path $local 'Temp'))
Add-Category 'windows-temp' 'Windows 临时文件' 'safe' $true `
    '系统临时目录，通常可以清理。少数文件可能正在使用，重启后再清理即可。' `
    @((Join-Path $windows 'Temp'))
Add-Category 'update-cache' 'Windows 更新缓存' 'safe' $true `
    '已下载的 Windows 更新包。需要时系统会重新下载；删除前建议先停止 Windows Update 服务。' `
    @((Join-Path $windows 'SoftwareDistribution\Download'))
Add-Category 'delivery-optimization' '传递优化缓存' 'safe' $true `
    '更新分发缓存，系统会自动重建。' `
    @((Join-Path $windows 'ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization'))
Add-Category 'prefetch' '预读文件' 'caution' $true `
    '用于加速程序启动的预读数据。删除后会自动重建，首次启动可能略慢。' `
    @((Join-Path $windows 'Prefetch'))
Add-Category 'thumbnail-cache' '缩略图与图标缓存' 'safe' $false `
    '资源管理器的缩略图和图标缓存，会自动重建。' `
    @((Join-Path $local 'Microsoft\Windows\Explorer')) `
    '^(thumbcache|iconcache)_.*\.db$'
Add-Category 'wer' 'Windows 错误报告' 'safe' $true `
    '崩溃报告和诊断转储。除非正在排查问题，否则通常可以删除。' `
    @(
        (Join-Path $programData 'Microsoft\Windows\WER\ReportArchive'),
        (Join-Path $programData 'Microsoft\Windows\WER\ReportQueue'),
        (Join-Path $programData 'Microsoft\Windows\WER\Temp')
    )
Add-Category 'crash-dumps' '崩溃转储' 'safe' $false `
    '用于调试崩溃的转储文件。除非正在排查崩溃，否则可以删除。' `
    @(
        (Join-Path $local 'CrashDumps'),
        (Join-Path $windows 'Minidump'),
        (Join-Path $windows 'MEMORY.DMP')
    )
Add-Category 'recycle-bin' '回收站' 'caution' $false `
    '你已经删除、暂存在回收站里的文件。清空后无法恢复。' `
    @([System.IO.Path]::Combine($systemRoot, '$Recycle.Bin')) `
    '' '^desktop\.ini$'
Add-Category 'windows-old' '旧版 Windows 安装' 'caution' $true `
    '系统升级后保留的旧版 Windows。删除可腾出大量空间，但会失去回退能力；建议用 Windows 磁盘清理。' `
    @([System.IO.Path]::Combine($systemRoot, 'Windows.old'))
Add-Category 'windows-logs' '系统日志缓存' 'caution' $true `
    'CBS 和 DISM 服务日志。排查系统问题时有用，通常可以清理。' `
    @(
        (Join-Path $windows 'Logs\CBS'),
        (Join-Path $windows 'Logs\DISM')
    )
$browserPaths = New-Object System.Collections.ArrayList
foreach ($browserRoot in @(
    (Join-Path $local 'Google\Chrome\User Data'),
    (Join-Path $local 'Microsoft\Edge\User Data')
)) {
    foreach ($candidate in (Get-BrowserCachePaths $browserRoot)) {
        if ($candidate) { [void]$browserPaths.Add($candidate) }
    }
}
Add-Category 'browser-cache' '浏览器缓存' 'safe' $false `
    'Chrome 和 Edge 的页面、代码和 GPU 缓存。建议先关闭浏览器；清理后网页首次加载会变慢。' `
    $browserPaths.ToArray()
Add-Category 'dev-caches' '开发工具缓存' 'caution' $false `
    'npm、pnpm、Yarn 和 pip 的下载缓存。需要时会重新下载依赖。' `
    @(
        (Join-Path $local 'npm-cache'),
        (Join-Path $local 'pnpm\store'),
        (Join-Path $local 'Yarn\Cache'),
        (Join-Path $local 'pip\Cache')
    )
if ($ExtraPath.Count -gt 0) {
    Add-Category 'custom' '自定义目录' 'caution' $false `
        '通过 -ExtraPath 附加的位置。删除前请确认内容。' `
        $ExtraPath
}

$results = New-Object System.Collections.ArrayList
foreach ($category in $categories) {
    $state = [pscustomobject]@{
        Bytes = [long]0
        Count = 0
        Top = New-Object System.Collections.ArrayList
        Truncated = $false
        Denied = 0
    }
    $deadline = [datetime]::Now.AddSeconds($script:PerCategory)
    foreach ($path in $category.Paths) {
        Scan-Path -Root $path -State $state -Deadline $deadline `
            -IncludePattern $category.IncludePattern -ExcludePattern $category.ExcludePattern
    }
    [void]$results.Add([pscustomobject]@{
        Id = $category.Id
        Name = $category.Name
        Safety = $category.Safety
        Admin = $category.Admin
        Description = $category.Description
        Bytes = $state.Bytes
        Count = $state.Count
        Top = @($state.Top | Sort-Object Size -Descending)
        Truncated = $state.Truncated
        Denied = $state.Denied
    })
}

$totalBytes = [long](($results | Measure-Object -Property Bytes -Sum).Sum)
$safeBytes = [long](($results | Where-Object { $_.Safety -eq 'safe' } | Measure-Object -Property Bytes -Sum).Sum)
$fileCount = [long](($results | Measure-Object -Property Count -Sum).Sum)

$driveTotal = [long]0
$driveFree = [long]0
try {
    $driveInfo = New-Object System.IO.DriveInfo('C')
    if ($driveInfo.IsReady) {
        $driveTotal = [long]$driveInfo.TotalSize
        $driveFree = [long]$driveInfo.AvailableFreeSpace
    }
} catch { }

$scannedAt = Get-Date
$visible = @($results | Where-Object { $_.Bytes -gt 0 -or $_.Denied -gt 0 -or $_.Truncated })

Write-Host ''
Write-Host ('C: 盘可清理扫描  ' + $scannedAt.ToString('yyyy-MM-dd HH:mm')) -ForegroundColor Cyan
if ($driveTotal -gt 0) {
    Write-Host ('C: 剩余 ' + (Format-Size $driveFree) + ' / 共 ' + (Format-Size $driveTotal))
}
Write-Host ('发现可清理：' + (Format-Size $totalBytes) + ' / ' + ('{0:N0}' -f $fileCount) + ' 个文件（其中通常可放心删除 ' + (Format-Size $safeBytes) + '）') -ForegroundColor Yellow
Write-Host ('只读扫描，不会删除任何文件。') -ForegroundColor DarkGray

foreach ($group in @(
    @{ Safety = 'safe'; Title = '通常可以放心删除'; Color = 'Green' },
    @{ Safety = 'caution'; Title = '删除前请确认'; Color = 'Yellow' }
)) {
    $items = @($visible | Where-Object { $_.Safety -eq $group.Safety } | Sort-Object Bytes -Descending)
    if ($items.Count -eq 0) { continue }
    Write-Host ''
    Write-Host ('[' + $group.Title + ']') -ForegroundColor $group.Color
    foreach ($item in $items) {
        $flags = @()
        if ($item.Admin) { $flags += '需管理员' }
        if ($item.Truncated) { $flags += '部分统计' }
        if ($item.Denied -gt 0) { $flags += ($item.Denied.ToString() + ' 个目录无权限') }
        $suffix = ''
        if ($flags.Count -gt 0) { $suffix = '  [' + ($flags -join '，') + ']' }
        Write-Host ('  {0,-14} {1,10}  {2,7} 个文件{3}' -f $item.Name, (Format-Size $item.Bytes), $item.Count, $suffix)
        if ($Detailed) {
            foreach ($file in $item.Top) {
                Write-Host ('      ' + (Format-Size $file.Size) + '  ' + $file.Path) -ForegroundColor DarkGray
            }
        }
    }
}

Write-Host ''

function Html-Encode {
    param([string]$Text)
    return [System.Net.WebUtility]::HtmlEncode($Text)
}

function Get-CategoryHtml {
    param($Item)
    $badges = ''
    if ($Item.Admin) { $badges += '<span class="badge warn">需管理员权限</span>' }
    if ($Item.Truncated) { $badges += '<span class="badge">部分统计</span>' }
    if ($Item.Denied -gt 0) { $badges += ('<span class="badge">' + $Item.Denied.ToString() + ' 个目录无权限</span>') }
    $files = ''
    if ($Item.Top.Count -gt 0) {
        foreach ($file in $Item.Top) {
            $files += '<li><code>' + (Html-Encode $file.Path) + '</code><span>' + (Format-Size $file.Size) + '</span></li>'
        }
    } else {
        $files = '<li class="empty">没有找到文件</li>'
    }
    return @'
<article class="card">
  <header>
    <h3>__NAME__</h3>
    <span class="size">__SIZE__</span>
  </header>
  <p class="meta">__COUNT__ 个文件 __BADGES__</p>
  <p>__DESCRIPTION__</p>
  <ul class="files">__FILES__</ul>
</article>
'@.Replace('__NAME__', (Html-Encode $Item.Name)).Replace('__SIZE__', (Format-Size $Item.Bytes)).Replace('__COUNT__', $Item.Count.ToString()).Replace('__BADGES__', $badges).Replace('__DESCRIPTION__', (Html-Encode $Item.Description)).Replace('__FILES__', $files)
}

if (-not $NoHtml) {
    $safeHtml = (@($visible | Where-Object { $_.Safety -eq 'safe' } | Sort-Object Bytes -Descending | ForEach-Object { Get-CategoryHtml $_ }) -join "`r`n")
    $cautionHtml = (@($visible | Where-Object { $_.Safety -ne 'safe' } | Sort-Object Bytes -Descending | ForEach-Object { Get-CategoryHtml $_ }) -join "`r`n")
    if (-not $safeHtml) { $safeHtml = '<p class="empty">没有发现可放心删除的内容。</p>' }
    if (-not $cautionHtml) { $cautionHtml = '<p class="empty">没有发现需要确认的内容。</p>' }

    $driveLine = '容量信息不可用'
    if ($driveTotal -gt 0) {
        $driveLine = '剩余 ' + (Format-Size $driveFree) + ' / 共 ' + (Format-Size $driveTotal)
    }

    $html = @'
<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>C 盘清理扫描报告</title>
<style>
  :root { color-scheme: light dark; --bg: #f6f7fb; --card: #fff; --text: #1f2329; --muted: #5f6672; --border: #dfe3ec; --accent: #4d6bfe; --warn: #c27c0e; --ok: #1a9d5a; }
  @media (prefers-color-scheme: dark) { :root { --bg: #15171c; --card: #1e2129; --text: #e8eaf0; --muted: #a3abb9; --border: #333845; --accent: #7f96ff; --warn: #e0a94a; --ok: #4cc98a; } }
  * { box-sizing: border-box; }
  body { margin: 0; padding: 32px 20px 48px; background: var(--bg); color: var(--text); font: 14px/1.6 -apple-system, BlinkMacSystemFont, "Segoe UI", "Microsoft YaHei", sans-serif; }
  main { max-width: 920px; margin: 0 auto; }
  h1 { margin: 0 0 4px; font-size: 22px; }
  .sub { color: var(--muted); margin: 0 0 24px; }
  .overview { display: flex; flex-wrap: wrap; gap: 16px; margin-bottom: 24px; }
  .metric { flex: 1 1 240px; padding: 16px 18px; background: var(--card); border: 1px solid var(--border); border-radius: 12px; }
  .metric .label { color: var(--muted); font-size: 12px; }
  .metric .value { font-size: 26px; font-weight: 600; margin: 2px 0; font-variant-numeric: tabular-nums; }
  .metric .meta { color: var(--muted); font-size: 12px; }
  h2 { font-size: 16px; margin: 28px 0 12px; }
  .card { padding: 14px 16px; background: var(--card); border: 1px solid var(--border); border-radius: 12px; margin-bottom: 10px; }
  .card header { display: flex; align-items: baseline; justify-content: space-between; gap: 12px; }
  .card h3 { margin: 0; font-size: 14px; }
  .card .size { font-variant-numeric: tabular-nums; font-weight: 600; }
  .meta { color: var(--muted); font-size: 12px; margin: 4px 0 6px; }
  .badge { display: inline-block; margin-left: 6px; padding: 0 6px; border: 1px solid var(--border); border-radius: 999px; color: var(--muted); font-size: 11px; }
  .badge.warn { border-color: var(--warn); color: var(--warn); }
  .card p { margin: 4px 0; }
  .files { list-style: none; margin: 8px 0 0; padding: 0; }
  .files li { display: flex; justify-content: space-between; gap: 12px; padding: 3px 0; border-top: 1px dashed var(--border); }
  .files li:first-child { border-top: 0; }
  .files code { min-width: 0; overflow-wrap: anywhere; color: var(--muted); font: 11px/1.5 Consolas, monospace; }
  .files span { flex: none; color: var(--muted); font-size: 11px; font-variant-numeric: tabular-nums; }
  .empty { color: var(--muted); }
  footer { margin-top: 28px; padding-top: 14px; border-top: 1px solid var(--border); color: var(--muted); font-size: 12px; }
  @media (max-width: 520px) { body { padding: 20px 14px 32px; } .metric { flex-basis: 100%; } }
</style>
</head>
<body>
<main>
  <h1>C 盘清理扫描报告</h1>
  <p class="sub">扫描时间：__TIME__ · 只读扫描，不会删除任何文件</p>
  <section class="overview">
    <div class="metric"><div class="label">发现可清理内容</div><div class="value">__TOTAL__</div><div class="meta">其中通常可放心删除 __SAFE__</div></div>
    <div class="metric"><div class="label">文件数量</div><div class="value">__COUNT__</div><div class="meta">__DENIED__</div></div>
    <div class="metric"><div class="label">C: 空间</div><div class="value">__FREE__</div><div class="meta">__DRIVE__</div></div>
  </section>
  <h2>通常可以放心删除</h2>
  __SAFE_HTML__
  <h2>删除前请确认</h2>
  __CAUTION_HTML__
  <footer>本报告由独立 PowerShell 脚本生成。删除前请确认内容；需要管理员权限的目录请使用管理员身份的终端。系统组件目录（WinSxS、Windows Installer）和页面文件已被有意排除。</footer>
</main>
</body>
</html>
'@
    $html = $html.Replace('__TIME__', (Html-Encode $scannedAt.ToString('yyyy-MM-dd HH:mm:ss')))
    $html = $html.Replace('__TOTAL__', (Format-Size $totalBytes))
    $html = $html.Replace('__SAFE__', (Format-Size $safeBytes))
    $html = $html.Replace('__COUNT__', ('{0:N0}' -f $fileCount))
    $html = $html.Replace('__DENIED__', ('无法读取的目录会在类别中标注'))
    $html = $html.Replace('__FREE__', (Format-Size $driveFree))
    $html = $html.Replace('__DRIVE__', (Html-Encode $driveLine))
    $html = $html.Replace('__SAFE_HTML__', $safeHtml)
    $html = $html.Replace('__CAUTION_HTML__', $cautionHtml)

    try {
        $parent = [System.IO.Path]::GetDirectoryName($ReportPath)
        if ($parent -and -not [System.IO.Directory]::Exists($parent)) {
            [void][System.IO.Directory]::CreateDirectory($parent)
        }
        [System.IO.File]::WriteAllText($ReportPath, $html, (New-Object System.Text.UTF8Encoding($false)))
        Write-Host ('HTML 报告已写入：' + $ReportPath) -ForegroundColor DarkGray
        if ($Open) { Start-Process -FilePath $ReportPath }
    } catch {
        Write-Warning ('无法写入 HTML 报告：' + $_.Exception.Message)
    }
}
