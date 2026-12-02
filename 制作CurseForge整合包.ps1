#Requires -Version 7.0
<#
=====================================================================
  Minecraft 实例 -> CurseForge 整合包 制作脚本
=====================================================================
  放在实例的游戏目录（与 mods 同级）即可。双击 "制作CurseForge整合包.cmd" 运行。
  适用于 PCL / HMCL / Prism / ATLauncher / 原版 .minecraft 等任意实例，
  只要该目录下有 mods 和版本 json（或 PCL\Setup.ini）即可。

  工作流程：
    1. 自动识别 Minecraft 版本 / 模组加载器版本（Forge / NeoForge /
       Fabric / Quilt），来源优先级：版本 json > PCL\Setup.ini（若存在）
    2. 扫描 mods\*.jar，逐个计算 CurseForge 指纹（MurmurHash2, seed=1,
       剔除 \t \n \r 空格 这些字节）—— 与 CurseForge 官方算法一致
    3. 调用 CurseForge 指纹接口，把 jar 换成 projectID / fileID
    4. 交互式填写 作者 / 版本号 / 整合包名称，勾选要打包的文件夹
    5. 生成 manifest.json + modlist.html + overrides\ 并打成 zip
       — 已命中 CurseForge 的 mod 只写 ID（由 CF 下载），不重复打包
       — 未命中 / 已下架 的 mod 原文件放进 overrides\mods\

  参数（可跳过交互，便于批量/测试）：
    -Author <str> -Version <str> -PackName <str> -Output <path>
    -Folders config,kubejs,...   -ApiKey <str>   -Yes（全部用默认值）

  只读实例目录，不修改任何原文件。
=====================================================================
#>
[CmdletBinding()]
param(
    [string]$Author,
    [string]$Version,
    [string]$PackName,
    [string]$Output,
    [string[]]$Folders,
    [string]$ApiKey,
    [switch]$Yes
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

$InstanceRoot = $PSScriptRoot
$ConfigPath   = Join-Path $InstanceRoot 'config.json'

# ---------------------------------------------------------------------
# 常量
# ---------------------------------------------------------------------
# 本工具不内置任何 API Key。首次运行会提示你粘贴自己的 CurseForge Core API Key，
# 保存到同目录的 config.json（该文件已被 .gitignore 忽略，切勿提交或分享）。

# 永不进入 overrides 的目录（启动器/游戏本体/缓存/调试输出）
$HardExclude = @(
    'mods', 'pcl', 'versions', 'libraries', 'assets', 'logs', 'crash-reports',
    'nativelibs', 'runtime', 'jre', 'temp', 'tmp', 'downloads', 'cache',
    '.git', '.cache', '.idea', '.vscode', 'backups', '.mixin.out', '.fabric'
)
# 目录默认不勾选（含个人数据/本机状态，通常不该分发）
$DefaultOff = @(
    'saves', 'screenshots', 'journeymap', 'xaero', 'xaerominimap', 'xaeroworldmap',
    'xaero-waypoints', 'xaeroworldmap', 'xaeropb', 'mapwriter', 'backups',
    'local', 'usercache', 'crash-reports', 'logs', 'replaymod', 'replay_recordings',
    'schematics', 'shaderpacks_cache'
)
# 顶层文件：永不打包（脚本自身 / 版本元数据 / 输出产物 / 日志）
$HardExcludeFilePatterns = @(
    '*.ps1', '*.cmd', 'config*.json', 'README*', 'LICENSE*', '.gitignore',
    '使用说明*', '*.zip', '*.log', '*.bak', '*.tmp'
)
# 顶层文件：默认不勾选（个人数据/本机缓存）
$DefaultOffFiles = @(
    'usercache.json', 'usernamecache.json', 'servers.dat', 'launcher_profiles.json',
    'trashslotsavestate.json', 'rhino.local.properties'
)

# 候选文件夹的推荐分组（仅用于排序展示）
$PreferredOrder = @(
    'config', 'defaultconfigs', 'kubejs', 'scripts', 'datapacks',
    'fancymenu', 'fmalphabeta', 'custommainmenu', 'fancymenu_data',
    'resourcepacks', 'shaderpacks', 'texturepacks',
    'patchouli_books', 'tinkers', 'openloader', 'structures',
    'defaultdata', 'packmenu', 'modmenu', 'cgm', 'immersive_aircraft'
)

# ---------------------------------------------------------------------
# 控制台输出小工具
# ---------------------------------------------------------------------
function Write-Title($t) {
    Write-Host ''
    Write-Host ('=' * 66) -ForegroundColor DarkCyan
    Write-Host "  $t" -ForegroundColor Cyan
    Write-Host ('=' * 66) -ForegroundColor DarkCyan
}
function Write-Step($t) { Write-Host "[*] $t" -ForegroundColor Cyan }
function Write-Ok($t)   { Write-Host "[+] $t" -ForegroundColor Green }
function Write-Warn2($t){ Write-Host "[!] $t" -ForegroundColor Yellow }
function Write-Err2($t) { Write-Host "[x] $t" -ForegroundColor Red }
function Write-Info($t) { Write-Host "    $t" -ForegroundColor Gray }

# ---------------------------------------------------------------------
# 配置文件
# ---------------------------------------------------------------------
function Get-DefaultConfig {
    [ordered]@{
        apiKey      = ''
        author      = ''
        packName    = ''
        version     = '1.0.0'
        lastOutput  = ''
        lastFolders = @()
    }
}
function Read-Config {
    $def = Get-DefaultConfig
    if (Test-Path -LiteralPath $ConfigPath) {
        try {
            $raw = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($k in @($def.Keys)) {
                if ($raw.PSObject.Properties.Name -contains $k) { $def[$k] = $raw.$k }
            }
        } catch {
            Write-Warn2 "配置文件解析失败，使用默认值：$($_.Exception.Message)"
        }
    }
    return $def
}
function Save-Config($cfg) {
    try {
        $json = $cfg | ConvertTo-Json -Depth 8
        [IO.File]::WriteAllText($ConfigPath, $json, (New-Object Text.UTF8Encoding($false)))
    } catch {
        Write-Warn2 "配置保存失败（不影响打包）：$($_.Exception.Message)"
    }
}

# ---------------------------------------------------------------------
# CurseForge 指纹算法（MurmurHash2, seed=1，剔除 9/10/13/32）
# 本实现已对真实 jar 与 CurseForge 接口结果逐字节校验一致
# ---------------------------------------------------------------------
if (-not ('CfMurmur2' -as [type])) {
    Add-Type -Language CSharp -TypeDefinition @'
using System;
using System.IO;
public static class CfMurmur2 {
    private const uint M = 0x5BD1E995u;
    public static uint FromFile(string path) {
        byte[] d = File.ReadAllBytes(path);
        int n = 0;
        for (int i = 0; i < d.Length; i++) {
            byte b = d[i];
            if (b != 9 && b != 10 && b != 13 && b != 32) { d[n++] = b; }
        }
        return Murmur(d, n);
    }
    private static uint Murmur(byte[] d, int len) {
        uint h = 1u ^ (uint)len;
        int i = 0, limit = len - 4;
        while (i <= limit) {
            uint k = (uint)(d[i] | (d[i + 1] << 8) | (d[i + 2] << 16) | (d[i + 3] << 24));
            k = (k * M) & 0xFFFFFFFFu; k ^= k >> 24; k = (k * M) & 0xFFFFFFFFu;
            h = (h * M) & 0xFFFFFFFFu; h ^= k; i += 4;
        }
        int rem = len - i;
        if (rem == 3) { h ^= (uint)(d[i] | (d[i + 1] << 8) | (d[i + 2] << 16)); h = (h * M) & 0xFFFFFFFFu; }
        else if (rem == 2) { h ^= (uint)(d[i] | (d[i + 1] << 8)); h = (h * M) & 0xFFFFFFFFu; }
        else if (rem == 1) { h ^= d[i]; h = (h * M) & 0xFFFFFFFFu; }
        h ^= h >> 13; h = (h * M) & 0xFFFFFFFFu; h ^= h >> 15;
        return h & 0xFFFFFFFFu;
    }
}
'@
}

# ---------------------------------------------------------------------
# CurseForge API
# ---------------------------------------------------------------------
$script:ActiveKey = $null

function Get-ApiKey($cfg) {
    if ($ApiKey) { return $ApiKey }
    if ($cfg.apiKey) { return $cfg.apiKey }
    return $null
}

function Invoke-CF {
    param([string]$Path, [string]$Method = 'GET', $Body = $null, [string]$Key)
    $headers = @{ 'Accept' = 'application/json'; 'x-api-key' = $Key }
    $params = @{ Uri = "https://api.curseforge.com$Path"; Method = $Method; Headers = $headers; TimeoutSec = 60 }
    if ($null -ne $Body) {
        $json = $Body | ConvertTo-Json -Depth 10 -Compress
        $params['Body'] = [Text.Encoding]::UTF8.GetBytes($json)
        $params['ContentType'] = 'application/json'
    }
    return Invoke-RestMethod @params
}

function Test-ApiKey($Key) {
    try {
        $null = Invoke-CF -Path '/v1/games' -Key $Key
        return $true
    } catch {
        $code = 0
        try { $code = [int]$_.Exception.Response.StatusCode } catch {}
        if ($code -eq 401 -or $code -eq 403) { return $false }
        throw
    }
}

function Resolve-ApiKey($cfg) {
    $key = Get-ApiKey $cfg
    if ($key) {
        Write-Step '校验 CurseForge API Key...'
        if (Test-ApiKey $key) { Write-Ok 'API Key 可用'; return $key }
        Write-Warn2 'config.json 里的 API Key 无效（401/403）。'
    } else {
        Write-Warn2 '尚未配置 CurseForge API Key。'
    }

    Write-Host ''
    Write-Host '  获取 API Key（免费，约 1 分钟）：' -ForegroundColor Yellow
    Write-Host '    1. 打开 https://console.curseforge.com' -ForegroundColor Gray
    Write-Host '    2. 用 CurseForge / Overwolf 账号登录' -ForegroundColor Gray
    Write-Host '    3. 左侧 "API Keys" -> "Create API Key"' -ForegroundColor Gray
    Write-Host '    4. 复制生成的 Key（形如 $2a$10$....，约 60 个字符）' -ForegroundColor Gray
    Write-Host '  ⚠ 这个 Key 等同于你的账号凭据：不要发给任何人，不要提交到 git。' -ForegroundColor Red
    Write-Host ''

    if ($Yes) {
        throw '缺少可用的 CurseForge API Key，且处于 -Yes 模式无法交互。请先在 config.json 里填写 apiKey。'
    }

    while ($true) {
        $userKey = Read-Host '粘贴你的 API Key（直接回车退出）'
        if ([string]::IsNullOrWhiteSpace($userKey)) { return $null }
        $userKey = $userKey.Trim()
        try {
            if (Test-ApiKey $userKey) {
                $cfg.apiKey = $userKey
                Save-Config $cfg
                Write-Ok 'Key 可用，已保存到 config.json（该文件已被 .gitignore 忽略，不要提交）'
                return $userKey
            }
            Write-Err2 '这个 Key 无效，请重试。'
        } catch {
            Write-Err2 "校验失败：$($_.Exception.Message)"
        }
    }
}

function Resolve-Fingerprints($hashes, $key) {
    # 返回: @{ ok = @{ fileId -> exactMatch对象 }; failed = @(hash...) }
    $exact = @{}
    $allMatchedHashes = New-Object 'System.Collections.Generic.HashSet[uint32]'
    $batch = 100
    $total = $hashes.Count
    for ($i = 0; $i -lt $total; $i += $batch) {
        $slice = $hashes[$i..([Math]::Min($i + $batch - 1, $total - 1))]
        Write-Host ("    指纹批次 {0}-{1} / {2}" -f ($i + 1), [Math]::Min($i + $batch, $total), $total) -ForegroundColor DarkGray
        $resp = Invoke-CF -Path '/v1/fingerprints/432' -Method POST -Body ([ordered]@{ fingerprints = @($slice) }) -Key $key
        $data = $resp.data
        if ($data.exactMatches) {
            foreach ($m in $data.exactMatches) {
                if ($null -eq $m -or $null -eq $m.file) { continue }
                $fpVal = [uint32]$m.file.fileFingerprint
                $exact[[int]$m.file.id] = $m
                [void]$allMatchedHashes.Add($fpVal)
            }
        }
        if ($data.exactFingerprints) { foreach ($h in $data.exactFingerprints) { [void]$allMatchedHashes.Add([uint32]$h) } }
        Start-Sleep -Milliseconds 120
    }
    $unmatched = @()
    foreach ($h in $hashes) { if (-not $allMatchedHashes.Contains([uint32]$h)) { $unmatched += $h } }
    return @{ exact = $exact; matchedHashes = $allMatchedHashes; unmatchedHashes = $unmatched }
}

function Resolve-ProjectStatus($projectIds, $key) {
    $result = @{}
    $list = @($projectIds | Sort-Object -Unique)
    $batch = 100
    for ($i = 0; $i -lt $list.Count; $i += $batch) {
        $slice = @($list[$i..([Math]::Min($i + $batch - 1, $list.Count - 1))])
        $resp = Invoke-CF -Path '/v1/mods' -Method POST -Body ([ordered]@{ modIds = $slice }) -Key $key
        if ($resp.data) { foreach ($p in $resp.data) { $result[[int]$p.id] = $p } }
        Start-Sleep -Milliseconds 120
    }
    return $result
}

# ---------------------------------------------------------------------
# 版本识别
# ---------------------------------------------------------------------
function Get-VersionInfo {
    $info = [ordered]@{
        mcVersion  = $null
        loaderType = $null   # forge / neoforge / fabric / quilt
        loaderVer  = $null
        source     = $null
    }

    # 1) 版本 json（同目录下带 libraries + mainClass + id 的那个 *.json）
    $jsonFile = $null
    foreach ($f in @(Get-ChildItem -LiteralPath $InstanceRoot -Filter '*.json' -File -Force)) {
        if ($f.Name -eq 'config.json' -or $f.Name -eq 'config.example.json') { continue }
        try {
            $j = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
        } catch { continue }
        if ($j -and $j.id -and $j.libraries) { $jsonFile = $f; $vj = $j; break }
    }

    if ($jsonFile) {
        $info.source = $jsonFile.Name
        if ($vj.clientVersion) { $info.mcVersion = [string]$vj.clientVersion }
        elseif ($vj.assetIndex -and $vj.assetIndex.id) { $info.mcVersion = [string]$vj.assetIndex.id }

        $libNames = @($vj.libraries | ForEach-Object { [string]$_.name })
        foreach ($n in $libNames) {
            if ($n -match '^net\.minecraftforge:fmlloader:(\d[\d\.]*)-([\d\.]+)') {
                $info.mcVersion = $matches[1]; $info.loaderType = 'forge'; $info.loaderVer = $matches[2]; break
            }
            if ($n -match '^net\.neoforged(?:\.[\w\.]+)?:neoforge:([\d\.]+)') {
                $info.loaderType = 'neoforge'; $info.loaderVer = $matches[1]; break
            }
            if ($n -match '^net\.fabricmc:fabric-loader:([\d\.\+a-zA-Z\-]+)') {
                $info.loaderType = 'fabric'; $info.loaderVer = $matches[1]; break
            }
            if ($n -match '^org\.quiltmc:quilt-loader:([\d\.\+a-zA-Z\-]+)') {
                $info.loaderType = 'quilt'; $info.loaderVer = $matches[1]; break
            }
        }
        if (-not $info.mcVersion -and $vj.id -match '^(1\.\d+(?:\.\d+)?)') { $info.mcVersion = $matches[1] }
    }

    # 2) PCL\Setup.ini 兜底 / 补齐（仅 PCL 实例会有这个文件）
    $setup = Join-Path $InstanceRoot 'PCL\Setup.ini'
    if (Test-Path -LiteralPath $setup) {
        $lines = Get-Content -LiteralPath $setup -Encoding UTF8
        $map = @{}
        foreach ($ln in $lines) { if ($ln -match '^\s*([^:]+):\s*(.*)$') { $map[$matches[1].Trim()] = $matches[2].Trim() } }
        if (-not $info.mcVersion -and $map['VersionVanillaName']) { $info.mcVersion = $map['VersionVanillaName'] }
        if (-not $info.loaderType) {
            if ($map['VersionForge'] -and $map['VersionForge'] -ne 'False') { $info.loaderType = 'forge'; $info.loaderVer = $map['VersionForge'] }
            elseif ($map['VersionNeoForge'] -and $map['VersionNeoForge'] -ne 'False') { $info.loaderType = 'neoforge'; $info.loaderVer = $map['VersionNeoForge'] }
            elseif ($map['VersionFabric'] -and $map['VersionFabric'] -ne 'False') { $info.loaderType = 'fabric'; $info.loaderVer = $map['VersionFabric'] }
            elseif ($map['VersionQuilt'] -and $map['VersionQuilt'] -ne 'False') { $info.loaderType = 'quilt'; $info.loaderVer = $map['VersionQuilt'] }
        }
        if (-not $info.source) { $info.source = 'PCL\Setup.ini' }
    }
    return $info
}

function Get-LoaderId($info) {
    if (-not $info.loaderType) { return $null }
    $v = $info.loaderVer
    switch ($info.loaderType) {
        'forge'    { return "forge-$v" }
        'fabric'   { return "fabric-$v" }
        'quilt'    { return "quilt-$v" }
        'neoforge' {
            # NeoForge 在 1.20.1 上需要带 MC 前缀
            if ($info.mcVersion -eq '1.20.1') { return "neoforge-1.20.1-$v" }
            return "neoforge-$v"
        }
    }
    return $null
}

# ---------------------------------------------------------------------
# 候选条目（顶层目录 + 顶层文件）
# ---------------------------------------------------------------------
function Get-PackCandidates {
    param([string[]]$ExcludeNames = @())
    $items = @()

    # 1) 顶层目录
    foreach ($d in @(Get-ChildItem -LiteralPath $InstanceRoot -Directory -Force -ErrorAction SilentlyContinue)) {
        $ln = $d.Name.ToLower()
        if ($HardExclude -contains $ln) { continue }
        if ($ln -like '*-natives') { continue }          # Forge/NeoForge 解压的原生库
        $items += [pscustomobject]@{
            Name    = $d.Name
            Path    = $d.FullName
            Kind    = 'Dir'
            Reparse = [bool]($d.Attributes -band [IO.FileAttributes]::ReparsePoint)
        }
    }

    # 2) 顶层文件（options.txt / servers.dat 等）
    foreach ($f in @(Get-ChildItem -LiteralPath $InstanceRoot -File -Force -ErrorAction SilentlyContinue)) {
        if ($ExcludeNames -contains $f.Name) { continue }
        $skip = $false
        foreach ($pat in $HardExcludeFilePatterns) { if ($f.Name -like $pat) { $skip = $true; break } }
        if ($skip) { continue }
        $items += [pscustomobject]@{
            Name    = $f.Name
            Path    = $f.FullName
            Kind    = 'File'
            Reparse = $false
        }
    }

    # 排序：目录在前（按推荐顺序），文件在后（按名称）
    $items = $items | Sort-Object `
        @{ Expression = { if ($_.Kind -eq 'File') { 1 } else { 0 } } }, `
        @{ Expression = { $i = [array]::IndexOf($PreferredOrder, $_.Name.ToLower()); if ($i -ge 0) { $i } else { 999 } } }, `
        Name
    return @($items)
}

function Get-FolderSizeStr($path) {
    try {
        if ($null -eq $path -or -not (Test-Path -LiteralPath $path)) { return '不存在' }
        $it = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        if (-not $it) { return '?' }
        if ($it.Attributes -band [IO.FileAttributes]::ReparsePoint) { return '(链接目录)' }
        if (-not $it.PSIsContainer) {
            $sum = [long]$it.Length
        } else {
            $sum = (Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue |
                    Measure-Object -Property Length -Sum).Sum
        }
        if ($null -eq $sum) { $sum = 0 }
        if ($sum -ge 1GB) { return ('{0:N2} GB' -f ($sum / 1GB)) }
        if ($sum -ge 1MB) { return ('{0:N1} MB' -f ($sum / 1MB)) }
        if ($sum -ge 1KB) { return ('{0:N0} KB' -f ($sum / 1KB)) }
        return ('{0} B' -f $sum)
    } catch { return '?' }
}

# ---------------------------------------------------------------------
# 打包（流式写入 zip，不产生临时副本）
# ---------------------------------------------------------------------
function New-ModpackZip {
    param(
        [string]$OutPath,
        [string]$ManifestJson,
        [string]$ModlistHtml,
        [array]$OverrideDirs,
        [array]$ExtraFiles   # @{ FullName=..., EntryName=... }  直接塞进 zip 的文件（如未匹配 mod）
    )
    if (Test-Path -LiteralPath $OutPath) { Remove-Item -LiteralPath $OutPath -Force }

    $fs  = [IO.File]::Create($OutPath)
    $enc = New-Object Text.UTF8Encoding($false)
    $zip = $null
    try {
        $zip = New-Object IO.Compression.ZipArchive -ArgumentList $fs, ([IO.Compression.ZipArchiveMode]::Create), $false, $enc

        # manifest.json
        $e = $zip.CreateEntry('manifest.json', [IO.Compression.CompressionLevel]::Optimal)
        $s = $e.Open(); $w = New-Object IO.StreamWriter($s, (New-Object Text.UTF8Encoding($false)))
        $w.Write($ManifestJson); $w.Flush(); $w.Dispose(); $s.Dispose()

        # modlist.html
        $e = $zip.CreateEntry('modlist.html', [IO.Compression.CompressionLevel]::Optimal)
        $s = $e.Open(); $w = New-Object IO.StreamWriter($s, (New-Object Text.UTF8Encoding($false)))
        $w.Write($ModlistHtml); $w.Flush(); $w.Dispose(); $s.Dispose()

        $count = 0
        $bytes = [long]0

        # overrides 目录树
        foreach ($od in $OverrideDirs) {
            $base = $od.Path
            $relBase = $od.Name
            $stack = New-Object System.Collections.Stack
            $stack.Push($base)
            while ($stack.Count -gt 0) {
                $cur = $stack.Pop()
                foreach ($f in [IO.Directory]::EnumerateFiles($cur)) {
                    $rel = $relBase + '/' + ([IO.Path]::GetRelativePath($base, $f) -replace '\\', '/')
                    $entryName = 'overrides/' + $rel
                    $entry = $zip.CreateEntry($entryName, [IO.Compression.CompressionLevel]::Optimal)
                    $es = $entry.Open(); $sr = [IO.File]::OpenRead($f)
                    $sr.CopyTo($es); $sr.Dispose(); $es.Dispose()
                    $count++; $bytes += (Get-Item -LiteralPath $f).Length
                }
                foreach ($d in [IO.Directory]::EnumerateDirectories($cur)) {
                    if ((Get-Item -LiteralPath $d).Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
                    $stack.Push($d)
                }
            }
        }

        # 额外文件（未匹配的 mod）
        foreach ($xf in $ExtraFiles) {
            $entry = $zip.CreateEntry($xf.EntryName, [IO.Compression.CompressionLevel]::Optimal)
            $es = $entry.Open(); $sr = [IO.File]::OpenRead($xf.FullName)
            $sr.CopyTo($es); $sr.Dispose(); $es.Dispose()
            $count++; $bytes += (Get-Item -LiteralPath $xf.FullName).Length
        }

        return @{ Files = $count; Bytes = $bytes }
    }
    finally {
        if ($zip) { $zip.Dispose() }
        $fs.Dispose()
    }
}

# =====================================================================
# 主流程
# =====================================================================
Write-Title 'Minecraft 实例 -> CurseForge 整合包'
Write-Info "实例目录：$InstanceRoot"

if (-not (Test-Path -LiteralPath (Join-Path $InstanceRoot 'mods'))) {
    Write-Err2 "没找到 mods 文件夹。请把脚本放在实例的游戏目录（与 mods 同级）再运行。"
    exit 1
}

# ---- 1. 版本识别 ----
Write-Step '识别 Minecraft 版本与模组加载器...'
$ver = Get-VersionInfo
if (-not $ver.mcVersion) {
    Write-Err2 '无法识别 Minecraft 版本。请检查版本 json（或 PCL\Setup.ini，仅 PCL 实例有）。'
    if (-not $Yes) { Read-Host '按回车退出' | Out-Null }
    exit 1
}
$loaderId = Get-LoaderId $ver
if (-not $loaderId) {
    Write-Err2 '无法识别模组加载器（Forge/NeoForge/Fabric/Quilt）。'
    Write-Info "检测结果：MC=$($ver.mcVersion) loader=$($ver.loaderType) ver=$($ver.loaderVer)"
    if (-not $Yes) { Read-Host '按回车退出' | Out-Null }
    exit 1
}
Write-Ok "Minecraft : $($ver.mcVersion)"
Write-Ok "加载器    : $loaderId  (来源: $($ver.source))"

# ---- 2. 配置 & API Key ----
$cfg = Read-Config
$key = Resolve-ApiKey $cfg
if (-not $key) {
    Write-Err2 '没有可用的 CurseForge API Key，无法继续（打包必须查询指纹）。'
    if (-not $Yes) { Read-Host '按回车退出' | Out-Null }
    exit 1
}

# ---- 3. 扫描 & 计算指纹 ----
Write-Step '扫描 mods 并计算 CurseForge 指纹...'
$modsDir = Join-Path $InstanceRoot 'mods'
$jarFiles = @(Get-ChildItem -LiteralPath $modsDir -File -Force -ErrorAction SilentlyContinue |
              Where-Object { $_.Extension -in @('.jar', '.litemod') })
if ($jarFiles.Count -eq 0) {
    Write-Err2 'mods 文件夹里没有 .jar 文件。'
    if (-not $Yes) { Read-Host '按回车退出' | Out-Null }
    exit 1
}
Write-Info "找到 $($jarFiles.Count) 个 jar，开始计算哈希..."
$hashToFiles = @{}   # uint32 -> List<FileInfo>
$hashes = New-Object System.Collections.Generic.List[uint32]
$done = 0
foreach ($f in $jarFiles) {
    $h = [CfMurmur2]::FromFile($f.FullName)
    if (-not $hashToFiles.ContainsKey($h)) { $hashToFiles[$h] = New-Object System.Collections.ArrayList; $hashes.Add($h) }
    [void]$hashToFiles[$h].Add($f)
    $done++
    if ($done % 10 -eq 0 -or $done -eq $jarFiles.Count) {
        Write-Host ("    已计算 {0}/{1}" -f $done, $jarFiles.Count) -ForegroundColor DarkGray
    }
}
Write-Ok "去重后 $($hashes.Count) 个唯一指纹"

# ---- 4. 查询指纹 ----
Write-Step '查询 CurseForge 指纹...'
$fpRes = Resolve-Fingerprints $hashes.ToArray() $key
Write-Ok "命中 $($fpRes.exact.Count) 个文件"

# ---- 5. 校验项目状态 ----
$projIds = @($fpRes.exact.Values | ForEach-Object { [int]$_.id })
Write-Step '校验项目状态（是否下架/未过审）...'
$projMap = Resolve-ProjectStatus $projIds $key

# ---- 6. 归类 ----
$matchedFiles = @()   # 进 manifest
$overrideMods = @()   # 进 overrides\mods
$warnings = @()
$seenFileIds = @{}

foreach ($kv in ($fpRes.exact.GetEnumerator() | Sort-Object { $_.Value.file.fileName })) {
    $m = $kv.Value
    $fid = [int]$m.file.id
    $projId = [int]$m.id
    $fobj = $m.file

    # 找对应本地文件
    $localFile = $null
    $fpVal = [uint32]$fobj.fileFingerprint
    if ($hashToFiles.ContainsKey($fpVal)) { $localFile = $hashToFiles[$fpVal][0] }

    $why = $null
    if ($null -eq $fobj.isAvailable -or $fobj.isAvailable -eq $false) { $why = '文件已下架' }
    elseif ($projMap.ContainsKey($projId) -and $projMap[$projId].status -ne 4) { $why = "项目状态异常($($projMap[$projId].status))" }

    if ($why) {
        if ($localFile) {
            $overrideMods += [pscustomobject]@{ File = $localFile; Reason = $why }
            $warnings += "$($localFile.Name) -> $why，已放入 overrides\mods"
        }
        continue
    }

    if ($seenFileIds.ContainsKey($fid)) { continue }  # 去重
    $seenFileIds[$fid] = $true
    $matchedFiles += [pscustomobject]@{
        ProjectID = $projId
        FileID    = $fid
        Name      = if ($projMap.ContainsKey($projId)) { $projMap[$projId].name } else { $fobj.fileName }
        Slug      = if ($projMap.ContainsKey($projId)) { $projMap[$projId].slug } else { $null }
        FileName  = $fobj.fileName
    }
}

# 未匹配的
$unmatchedLocal = @()
foreach ($h in $fpRes.unmatchedHashes) {
    if ($hashToFiles.ContainsKey($h)) {
        foreach ($f in $hashToFiles[$h]) {
            $unmatchedLocal += [pscustomobject]@{ File = $f; Reason = 'CurseForge 未收录' }
        }
    }
}
foreach ($u in $unmatchedLocal) { $warnings += "$($u.File.Name) -> CurseForge 未收录，已放入 overrides\mods" }
$overrideMods += $unmatchedLocal

Write-Ok "写进 manifest 的 mod：$($matchedFiles.Count)"
if ($overrideMods.Count -gt 0) {
    Write-Warn2 "放进 overrides\mods 的 mod：$($overrideMods.Count)（这些会以文件形式分发，注意授权）"
}

# ---- 7. 交互：作者 / 版本 / 名称 ----
$defaultAuthor  = if ($Author) { $Author } elseif ($cfg.author) { $cfg.author } else { '' }
$defaultVersion = if ($Version) { $Version } elseif ($cfg.version) { $cfg.version } else { '1.0.0' }
$defaultName    = if ($PackName) { $PackName } elseif ($cfg.packName) { $cfg.packName } else {
    $dirName = Split-Path $InstanceRoot -Leaf
    if ($ver.mcVersion -and $dirName -like "*$($ver.mcVersion)*") { $dirName } else { "$dirName" }
}

$packAuthor  = $defaultAuthor
$packVersion = $defaultVersion
$packName    = $defaultName

# ---- 候选条目（顶层目录 + 顶层文件）----
$verJsonName = if ($ver.source -and $ver.source -like '*.json') { $ver.source } else { $null }
$excludeNames = @()
if ($verJsonName) {
    $excludeNames += $verJsonName
    $excludeNames += ([IO.Path]::GetFileNameWithoutExtension($verJsonName) + '.jar')
}

$candidates = @(Get-PackCandidates -ExcludeNames $excludeNames)
$selected = @{}
$lastFolders = @()
if ($cfg.lastFolders) { $lastFolders = @($cfg.lastFolders) }

foreach ($c in $candidates) {
    $ln = $c.Name.ToLower()
    $on = $true
    if ($c.Kind -eq 'File') {
        if ($DefaultOffFiles -contains $ln) { $on = $false }
    } else {
        foreach ($t in $DefaultOff) { if ($ln -eq $t -or $ln.StartsWith($t)) { $on = $false; break } }
    }
    if ($Folders -and $Folders.Count -gt 0) { $on = ($Folders -contains $c.Name) }
    elseif ($lastFolders.Count -gt 0 -and -not $Yes) { $on = ($lastFolders -contains $c.Name) }
    $selected[$c.Name] = $on
}

function Show-Preview {
    param($pName, $pVer, $pAuthor, $mcV, $ldr, $mFiles, $oMods, $sel, $cands)
    Write-Host ''
    Write-Host '----- manifest.json 预览 -----' -ForegroundColor Magenta
    $obj = [ordered]@{
        manifestType    = 'minecraftModpack'
        manifestVersion = 1
        name            = $pName
        version         = $pVer
        author          = $pAuthor
        minecraft       = [ordered]@{ version = $mcV; modLoaders = @([ordered]@{ id = $ldr; primary = $true }) }
        overrides       = 'overrides'
        files           = @($mFiles | ForEach-Object { [ordered]@{ projectID = $_.ProjectID; fileID = $_.FileID; required = $true } })
    }
    $preview = $obj | ConvertTo-Json -Depth 10
    if ($preview.Length -gt 3000) { $preview = $preview.Substring(0, 3000) + "`n... (共 $($mFiles.Count) 个 mod，已截断显示)" }
    Write-Host $preview -ForegroundColor DarkGray
    Write-Host ''
    Write-Host "  files 数量 : $($mFiles.Count)" -ForegroundColor Gray
    Write-Host "  overrides\mods : $($oMods.Count) 个未匹配 mod" -ForegroundColor Gray
    $selDirs  = @($cands | Where-Object { $_.Kind -ne 'File' -and $sel[$_.Name] } | ForEach-Object { $_.Name })
    $selFiles = @($cands | Where-Object { $_.Kind -eq 'File' -and $sel[$_.Name] } | ForEach-Object { $_.Name })
    Write-Host "  打包文件夹 : $(if ($selDirs.Count) { $selDirs -join ', ' } else { '(无)' })" -ForegroundColor Gray
    Write-Host "  打包文件   : $(if ($selFiles.Count) { $selFiles -join ', ' } else { '(无)' })" -ForegroundColor Gray
    Write-Host '------------------------------' -ForegroundColor Magenta
}

function Edit-Folders {
    param($sel, $cands)
    while ($true) {
        Write-Host ''
        Write-Host '===== 选择要打包进 overrides 的目录 / 文件 =====' -ForegroundColor Cyan
        $i = 0
        foreach ($c in $cands) {
            $i++
            $mark  = if ($sel[$c.Name]) { '[√]' } else { '[ ]' }
            $color = if ($sel[$c.Name]) { 'Green' } else { 'Gray' }
            $tag   = if ($c.Kind -eq 'File') { '文件' } else { '目录' }
            $size  = Get-FolderSizeStr $c.Path
            Write-Host ("  {0,2}) {1} [{2}] {3,-26} {4}" -f $i, $mark, $tag, $c.Name, $size) -ForegroundColor $color
        }
        Write-Host '  A) 全选    N) 全不选    C) 确认返回' -ForegroundColor Yellow
        Write-Host '  可一次输入多个编号，用空格或逗号分隔，例如：2 3 4' -ForegroundColor DarkGray
        Write-Host '  （版本 json/jar、脚本自身、缓存、日志已自动排除）' -ForegroundColor DarkGray
        $ans = Read-Host '输入编号切换勾选'

        if ($ans -match '^[Aa]$') { foreach ($c in $cands) { $sel[$c.Name] = $true };  continue }
        if ($ans -match '^[Nn]$') { foreach ($c in $cands) { $sel[$c.Name] = $false }; continue }
        if ($ans -match '^[Cc]$') { return }

        $parts   = @($ans -split '[\s,，;；]+' | Where-Object { $_ -ne '' })
        $changed = $false
        foreach ($part in $parts) {
            if ($part -match '^\d+$') {
                $n = [int]$part
                if ($n -ge 1 -and $n -le $cands.Count) {
                    $nm = $cands[$n - 1].Name
                    $sel[$nm] = -not $sel[$nm]
                    $changed = $true
                }
            }
        }
        if (-not $changed) { Write-Warn2 '无效输入，请输入编号（如 2 3 4）、A、N 或 C' }
    }
}

if ($Yes) {
    Write-Info "非交互模式：author='$packAuthor' version='$packVersion' name='$packName'"
} else {
    while ($true) {
        Write-Host ''
        Write-Host '===== 整合包信息 =====' -ForegroundColor Cyan
        Write-Host ("  [1] 作者   : {0}" -f $(if ($packAuthor) { $packAuthor } else { '(未填写)' })) -ForegroundColor White
        Write-Host ("  [2] 版本号 : {0}" -f $packVersion) -ForegroundColor White
        Write-Host ("  [3] 名称   : {0}" -f $packName) -ForegroundColor White
        Write-Host '  [4] 选择要打包的文件夹' -ForegroundColor White
        Write-Host '  [5] 预览 manifest.json' -ForegroundColor White
        Write-Host '  [6] 开始打包' -ForegroundColor Green
        Write-Host '  [0] 退出' -ForegroundColor DarkGray
        $choice = Read-Host '请选择'
        switch ($choice) {
            '1' { $v = Read-Host "作者（当前 '$packAuthor'）"; if (-not [string]::IsNullOrWhiteSpace($v)) { $packAuthor = $v.Trim() } }
            '2' { $v = Read-Host "版本号（当前 '$packVersion'）"; if (-not [string]::IsNullOrWhiteSpace($v)) { $packVersion = $v.Trim() } }
            '3' { $v = Read-Host "名称（当前 '$packName'）"; if (-not [string]::IsNullOrWhiteSpace($v)) { $packName = $v.Trim() } }
            '4' { Edit-Folders -sel $selected -cands $candidates }
            '5' { Show-Preview -pName $packName -pVer $packVersion -pAuthor $packAuthor -mcV $ver.mcVersion -ldr $loaderId -mFiles $matchedFiles -oMods $overrideMods -sel $selected -cands $candidates }
            '6' { break }
            '0' { Write-Info '已退出。'; exit 0 }
            default { Write-Warn2 '无效选择' }
        }
        if ($choice -eq '6') { break }
    }
    if (-not $packAuthor) {
        Write-Warn2 '作者为空，manifest 里 author 会写成空字符串。'
    }
}

# 保存偏好
$cfg.author   = $packAuthor
$cfg.version  = $packVersion
$cfg.packName = $packName
$cfg.lastFolders = @($candidates | Where-Object { $selected[$_.Name] } | ForEach-Object { $_.Name })
Save-Config $cfg

# ---- 8. 输出路径 ----
$safeName = ($packName -replace '[\\/:*?"<>|]', '_')
if ($Output) {
    $outPath = $Output
} elseif ($cfg.lastOutput -and (Split-Path $cfg.lastOutput -Parent)) {
    $outPath = Join-Path (Split-Path $cfg.lastOutput -Parent) ("{0} {1}.zip" -f $safeName, $packVersion)
} else {
    $outPath = Join-Path $InstanceRoot ("{0} {1}.zip" -f $safeName, $packVersion)
}
if (-not $Yes -and -not $Output) {
    Write-Host ("  默认输出：{0}" -f $outPath) -ForegroundColor DarkGray
    $v = Read-Host '输出路径（直接回车使用默认）'
    if (-not [string]::IsNullOrWhiteSpace($v)) { $outPath = $v.Trim().Trim('"') }
}
$cfg.lastOutput = $outPath
Save-Config $cfg

# ---- 9. 组装 & 写 zip ----
Write-Step '组装 manifest 与 overrides...'
$manifestObj = [ordered]@{
    manifestType    = 'minecraftModpack'
    manifestVersion = 1
    name            = $packName
    version         = $packVersion
    author          = $packAuthor
    files           = @($matchedFiles | ForEach-Object { [ordered]@{ projectID = $_.ProjectID; fileID = $_.FileID; required = $true } })
    overrides       = 'overrides'
    minecraft       = [ordered]@{
        version    = $ver.mcVersion
        modLoaders = @([ordered]@{ id = $loaderId; primary = $true })
    }
}
$manifestJson = $manifestObj | ConvertTo-Json -Depth 10

# modlist.html
$sb = New-Object Text.StringBuilder
[void]$sb.Append("<ul>`r`n")
foreach ($mf in ($matchedFiles | Sort-Object Name)) {
    if ($mf.Slug) {
        [void]$sb.Append("  <li><a href=""https://www.curseforge.com/projects/$($mf.ProjectID)"">$([System.Security.SecurityElement]::Escape($mf.Name))</a></li>`r`n")
    } else {
        [void]$sb.Append("  <li>$([System.Security.SecurityElement]::Escape($mf.Name))</li>`r`n")
    }
}
foreach ($om in $overrideMods) {
    [void]$sb.Append("  <li>$([System.Security.SecurityElement]::Escape($om.File.Name)) （未在 CurseForge 收录）</li>`r`n")
}
[void]$sb.Append("</ul>`r`n")

# overrides 目录
$overrideDirs = @()
$rootFiles    = @()
foreach ($c in $candidates) {
    if (-not $selected[$c.Name]) { continue }
    if ($c.Kind -eq 'File') { $rootFiles += $c }
    else { $overrideDirs += [pscustomobject]@{ Name = $c.Name; Path = $c.Path } }
}

# 额外文件：未匹配 mod + 勾选的顶层文件（如 options.txt）
$extraFiles = @()
foreach ($om in $overrideMods) {
    $extraFiles += [pscustomobject]@{ FullName = $om.File.FullName; EntryName = "overrides/mods/$($om.File.Name)" }
}
foreach ($rf in $rootFiles) {
    $extraFiles += [pscustomobject]@{ FullName = $rf.Path; EntryName = "overrides/$($rf.Name)" }
}

Write-Step "写入 zip：$outPath"
$res = New-ModpackZip -OutPath $outPath -ManifestJson $manifestJson -ModlistHtml $sb.ToString() -OverrideDirs $overrideDirs -ExtraFiles $extraFiles
Write-Ok "完成：$outPath"

# ---- 10. 汇报 ----
Write-Title '打包结果'
Write-Host ("  Minecraft   : {0}" -f $ver.mcVersion) -ForegroundColor White
Write-Host ("  加载器       : {0}" -f $loaderId) -ForegroundColor White
Write-Host ("  整合包名称   : {0}" -f $packName) -ForegroundColor White
Write-Host ("  作者         : {0}" -f $(if ($packAuthor) { $packAuthor } else { '(空)' })) -ForegroundColor White
Write-Host ("  版本号       : {0}" -f $packVersion) -ForegroundColor White
Write-Host ("  manifest mod : {0} 个（由 CurseForge 下载）" -f $matchedFiles.Count) -ForegroundColor Green
Write-Host ("  overrides\mods: {0} 个（随包分发）" -f $overrideMods.Count) -ForegroundColor $(if ($overrideMods.Count) { 'Yellow' } else { 'Green' })
Write-Host ("  zip 内文件数 : {0}" -f $res.Files) -ForegroundColor White
Write-Host ("  zip 体积     : {0:N2} MB" -f ($res.Bytes / 1MB)) -ForegroundColor White
Write-Host ("  输出路径     : {0}" -f $outPath) -ForegroundColor Cyan

if ($warnings.Count -gt 0) {
    Write-Host ''
    Write-Host '  需要留意的文件：' -ForegroundColor Yellow
    foreach ($w in $warnings) { Write-Info $w }
}

Write-Host ''
Write-Host '  下一步：把生成的 zip 直接上传到 CurseForge（Project -> Files -> Upload File）。' -ForegroundColor Gray
Write-Host '  注意：随包分发的 overrides\mods 里的文件需要原作者的授权/许可证允许再分发。' -ForegroundColor Gray

if (-not $Yes) { Read-Host '按回车退出' | Out-Null }
