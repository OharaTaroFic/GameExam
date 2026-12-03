#Requires -Version 5.1
<#
  体験授業（UnityExamD）の作品 まとめてビルド
  ダブルクリック用。引数なしで動きます。
  UnityExamC の道具（Tools\UnityExamC_ビルドツール）を写して、D 用に直したもの（2026-12-01）。
  C との違い: D はコーディング体験（体験①〜③）があるので、空のままの体験と、コンパイルが通らなかった体験を、
  作品の中の CodingFiles\answer の答えに差し替えてからビルドする（生徒が持ち帰るゲームを必ず遊べるようにするため）。

  2026-12-03 の改修（動きが不安定だった件の対策）:
  ・実行ごとに _ログ\<日時> のフォルダを作り、ログ・結果一覧・実行の記録を残す（前の回を上書きしない）
  ・失敗の理由をログから判定して、画面と結果一覧に出す（前の ExamC の道具にあった判定を戻した）
  ・ログに成功の印が出て index.html ができたら成功とする。そのあと Unity が自分で終わらなければ止める
  ・ログも CPU も動かない Unity は「固まった」として止める。1 件にかける時間にも上限を設ける
  ・失敗した作品・固まった作品は、全部終わったあとに 1 件ずつ、1 回だけ自動でやり直す
  ・この窓を閉じたり Ctrl+C で止めたりしたら、作業中の Unity も一緒に止まる
  ・この窓の簡易編集モードを切る（窓をクリックしても止まらない）
  ・画面の表示を、日本語の幅で数えて窓に収まるように描き直す
#>

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = 'Stop'

# ==================================================================
# 設定（ここの数字を変えれば、動きを変えられます）
# ==================================================================
$MaxParallel  = 2     # 同時に動かす Unity の数（メモリとコア数から決まる数より大きくはしない）
$StallMinutes = 15    # Unity のログも CPU も動かない時間がこれを超えたら「固まった」として止める
$LimitMinutes = 60    # 1 件にかける時間の上限。超えたら止める
$ExitGraceSec = 120   # 成功（または失敗）の印がログに出てから、Unity が自分で終わるのを待つ秒数

# 確かめる作業用（ふだんは使わない）: 環境変数で上の値を変えられる
if ($env:EXAMBUILD_PARALLEL) { $MaxParallel  = [int]$env:EXAMBUILD_PARALLEL }
if ($env:EXAMBUILD_STALL)    { $StallMinutes = [double]$env:EXAMBUILD_STALL }
if ($env:EXAMBUILD_LIMIT)    { $LimitMinutes = [double]$env:EXAMBUILD_LIMIT }
if ($env:EXAMBUILD_GRACE)    { $ExitGraceSec = [int]$env:EXAMBUILD_GRACE }

$Base     = Split-Path $PSScriptRoot -Parent
$SrcRoot  = Join-Path $Base '作品を入れる'
$OutDir   = Join-Path $Base '完成したゲーム'
$LogDir   = Join-Path $OutDir '_ログ'
$WorkDir  = Join-Path $OutDir '_作業中'
$MapFile  = Join-Path $LogDir '対応表.csv'
$CsScript = Join-Path $PSScriptRoot 'BatchBuild.cs'

# コーディング体験のスクリプト（作品の Assets\Script の中）と、体験の番号
$CodingFiles = [ordered]@{ 'Player.cs' = '体験①'; 'GameDirector.cs' = '体験②'; 'Enemy.cs' = '体験③' }

function Line { Write-Host ('-' * 64) -ForegroundColor DarkGray }
function Title($t) { Write-Host ''; Line; Write-Host "  $t" -ForegroundColor Cyan; Line }
function Bad($t)  { Write-Host "  $t" -ForegroundColor Red }
function Good($t) { Write-Host "  $t" -ForegroundColor Green }
function Warn($t) { Write-Host "  $t" -ForegroundColor Yellow }

function Stop-Here($msg) {
    Write-Host ''; Bad '■ 中断しました'; Write-Host ''; Write-Host $msg; Write-Host ''
    Read-Host 'Enterキーで閉じます'; exit 1
}

# ==================================================================
# 0. Windows の機能を使う準備（簡易編集モードを切る・窓を閉じたら Unity も止める）
#    使えなくてもビルドはできるので、失敗しても先へ進む
# ==================================================================
$script:NativeReady = $false
$script:JobReady    = $false
try {
    if (-not ('ExamBuildNative' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ExamBuildNative {
    [DllImport("kernel32.dll")] static extern IntPtr GetStdHandle(int n);
    [DllImport("kernel32.dll")] static extern bool GetConsoleMode(IntPtr h, out uint m);
    [DllImport("kernel32.dll")] static extern bool SetConsoleMode(IntPtr h, uint m);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateJobObject(IntPtr a, string n);
    [DllImport("kernel32.dll")] static extern bool SetInformationJobObject(IntPtr j, int c, IntPtr info, uint len);
    [DllImport("kernel32.dll")] static extern bool AssignProcessToJobObject(IntPtr j, IntPtr p);

    static uint savedMode; static bool saved;
    // 簡易編集モード（窓をクリックすると、選んでいる間プログラムが止まる）を切る
    public static bool DisableQuickEdit() {
        IntPtr h = GetStdHandle(-10);
        uint m; if (!GetConsoleMode(h, out m)) return false;
        savedMode = m; saved = true;
        return SetConsoleMode(h, (m & ~0x0040u) | 0x0080u);
    }
    public static void RestoreConsole() { if (saved) SetConsoleMode(GetStdHandle(-10), savedMode); }

    [StructLayout(LayoutKind.Sequential)] struct BASIC { public long a; public long b; public uint LimitFlags; public UIntPtr c; public UIntPtr d; public uint e; public UIntPtr f; public uint g; public uint h; }
    [StructLayout(LayoutKind.Sequential)] struct IOC { public ulong a, b, c, d, e, f; }
    [StructLayout(LayoutKind.Sequential)] struct EXT { public BASIC Basic; public IOC Io; public UIntPtr p1, p2, p3, p4; }
    static IntPtr job = IntPtr.Zero;
    // この窓（PowerShell）が終わると、中に入れたプロセスを Windows が止める「入れ物」を作る
    public static bool CreateKillOnCloseJob() {
        job = CreateJobObject(IntPtr.Zero, null);
        if (job == IntPtr.Zero) return false;
        EXT info = new EXT(); info.Basic.LimitFlags = 0x2000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
        int len = Marshal.SizeOf(typeof(EXT));
        IntPtr p = Marshal.AllocHGlobal(len);
        try { Marshal.StructureToPtr(info, p, false); return SetInformationJobObject(job, 9, p, (uint)len); }
        finally { Marshal.FreeHGlobal(p); }
    }
    public static bool AddProcess(IntPtr processHandle) { return job != IntPtr.Zero && AssignProcessToJobObject(job, processHandle); }
}
'@
    }
    $script:NativeReady = $true
    [void][ExamBuildNative]::DisableQuickEdit()
    $script:JobReady = [ExamBuildNative]::CreateKillOnCloseJob()
} catch { }

Clear-Host
Title '体験授業の作品 まとめてビルド'

# ==================================================================
# 1. 準備チェック
# ==================================================================
if (-not (Test-Path $SrcRoot))  { Stop-Here "「作品を入れる」フォルダが見つかりません。`nファイル一式をコピーし直してください。" }
if (-not (Test-Path $CsScript)) { Stop-Here "「tools」フォルダの BatchBuild.cs がありません。`nファイル一式をコピーし直してください。" }

$hubRoots = @('C:\Program Files\Unity\Hub\Editor', 'C:\Program Files (x86)\Unity\Hub\Editor')
$secondary = Join-Path $env:APPDATA 'UnityHub\secondaryInstallPath.json'
if (Test-Path $secondary) {
    $p = (Get-Content $secondary -Raw).Trim().Trim('"')
    if ($p) { $hubRoots += (Join-Path $p 'Editor'); $hubRoots += $p }
}
foreach ($d in @('D:', 'E:', 'F:')) {
    $hubRoots += "$d\Program Files\Unity\Hub\Editor"; $hubRoots += "$d\Unity\Hub\Editor"
}
$hubRoots = $hubRoots | Where-Object { Test-Path $_ } | Select-Object -Unique
if (@($hubRoots).Count -eq 0) { Stop-Here "Unity が見つかりませんでした。`nこのパソコンに Unity Hub と Unity 本体が入っているか確認してください。" }

$installed = @()
foreach ($r in $hubRoots) {
    Get-ChildItem $r -Directory -ErrorAction SilentlyContinue | ForEach-Object {
        $exe = Join-Path $_.FullName 'Editor\Unity.exe'
        if (Test-Path $exe) { $installed += [pscustomobject]@{ Version = $_.Name; Exe = $exe } }
    }
}
if ($installed.Count -eq 0) { Stop-Here 'Unity 本体（Unity.exe）が見つかりませんでした。' }

Write-Host ''
Write-Host '  このパソコンに入っている Unity:'
$installed | ForEach-Object { Write-Host "    ・$($_.Version)" }

# 動いている Unity のうち、「作品を入れる」の作品を開いているもの（前回のビルドの残り、または手で開いた Unity）
function Get-LeftoverUnity {
    try {
        return @(Get-CimInstance Win32_Process -Filter "Name='Unity.exe'" -ErrorAction Stop |
            Where-Object { $_.CommandLine -and $_.CommandLine.IndexOf($SrcRoot, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
    } catch { return @() }
}

# フォルダを中身ごと消す。消えたら $true
# Library の中には 260 文字を超えるパスのファイルがあり、Remove-Item では消し残すので、
# 長いパスでも消せる「\\?\」付きの rd を使う
function Remove-Folder([string]$Path) {
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    if ($full.Length -lt 4) { return $false }   # ドライブの直下などは消さない
    if (-not (Test-Path -LiteralPath $full)) { return $true }
    & cmd.exe /c "rd /s /q `"\\?\$full`" 2>nul"
    return (-not (Test-Path -LiteralPath $full))
}

# Unity とその子のプロセスをまとめて止める
function Stop-Tree([int]$Id) {
    try { Start-Process -FilePath 'taskkill.exe' -ArgumentList '/PID', $Id, '/T', '/F' -WindowStyle Hidden -Wait } catch { }
}

$left = Get-LeftoverUnity
if ($left.Count -gt 0) {
    Write-Host ''
    Warn "■ 「作品を入れる」の作品を開いている Unity が $($left.Count) 個 動いています"
    Write-Host '    前回のビルドの残りか、手で開いた Unity です。'
    Write-Host '    このままビルドすると、その作品は失敗します。'
    Write-Host '    （手で開いた Unity で保存していない変更は、止めると消えます）'
    Write-Host ''
    $ans = Read-Host '  止めてから始めてよければ y を入力して Enter（やめる場合はそのまま Enter）'
    if ($ans -ne 'y') { Write-Host '  やめました。'; Read-Host '  Enterキーで閉じます'; exit 0 }
    foreach ($u in $left) { Stop-Tree ([int]$u.ProcessId) }
    Start-Sleep -Seconds 2
    if ((Get-LeftoverUnity).Count -gt 0) { Stop-Here 'Unity を止められませんでした。パソコンを再起動してから、もう一度実行してください。' }
    Good '  止めました。'
}

New-Item -ItemType Directory -Force -Path $OutDir, $LogDir | Out-Null
# 前の回が途中で終わったときの作業フォルダの残りを片付ける（動いている Unity が無いことは上で確かめた）
Remove-Item $WorkDir -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null

# ==================================================================
# 2. 作品の名前を決めるしくみ
#    [生徒が最後に保存した日]_[タイトル画面の「制作：〇〇」の〇〇]  例: 20261017_やまだ
# ==================================================================

# シーンのファイルの中の文字（YAML）を、ふつうの文字に戻す
function ConvertFrom-YamlText([string]$v) {
    $v = $v.Trim()
    if ($v.StartsWith('"') -and $v.EndsWith('"') -and $v.Length -ge 2) {
        $v = $v.Substring(1, $v.Length - 2)
        $v = [regex]::Replace($v, '\\u([0-9A-Fa-f]{4})', { param($m) [string][char][Convert]::ToInt32($m.Groups[1].Value, 16) })
        $v = $v.Replace('\"', '"').Replace('\n', ' ').Replace('\\', '\')
    } elseif ($v.StartsWith("'") -and $v.EndsWith("'") -and $v.Length -ge 2) {
        $v = $v.Substring(1, $v.Length - 2).Replace("''", "'")
    }
    return $v
}

# タイトル画面（Assets\TitleScene.unity）の「Name」という部品の文字を読む。見つからなければ $null
function Get-TitleName([string]$ProjectPath) {
    $scene = Join-Path $ProjectPath 'Assets\TitleScene.unity'
    if (-not (Test-Path $scene)) { return $null }
    $text = [IO.File]::ReadAllText($scene, [Text.Encoding]::UTF8)
    $blocks = [regex]::Split($text, '(?m)^--- ')
    $go = $blocks | Where-Object { $_ -match '^!u!1 &\d+' -and $_ -match '(?m)^\s*m_Name: Name\s*$' } | Select-Object -First 1
    if (-not $go) { return $null }
    foreach ($m in [regex]::Matches($go, 'component: \{fileID: (\d+)\}')) {
        $id = $m.Groups[1].Value
        $comp = $blocks | Where-Object { $_ -match "^!u!114 &$id\b" } | Select-Object -First 1
        if ($comp -and $comp -match '(?m)^\s*m_Text: (.*)$') { return (ConvertFrom-YamlText $Matches[1]) }
    }
    return $null
}

# フォルダ名や URL に使えない・使いにくい文字を _ にする
function ConvertTo-SafeName([string]$s) {
    $s = $s -replace '[\\/:*?"<>|#%&+\s]', '_'
    $s = $s.Trim('_', '.', ' ')
    if ($s.Length -gt 40) { $s = $s.Substring(0, 40) }
    return $s
}

# 生徒が最後に保存した日（Assets の中でいちばん新しいファイルの日付）
function Get-LastSavedDate([string]$ProjectPath) {
    $last = Get-ChildItem (Join-Path $ProjectPath 'Assets') -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch '\\_OCBuild\\' } |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($last) { return $last.LastWriteTime.ToString('yyyyMMdd') }
    return (Get-Date).ToString('yyyyMMdd')
}

# 元のフォルダ名 → できた作品のフォルダ名 の対応表（やり直したときに同じ名前を使うため）
$map = [ordered]@{}
if (Test-Path $MapFile) {
    try { Import-Csv $MapFile -Encoding UTF8 | ForEach-Object { $map[$_.元のフォルダ] = $_.作品名 } } catch { }
}
function Save-Map {
    $map.GetEnumerator() | ForEach-Object { [pscustomobject]@{ 元のフォルダ = $_.Key; 作品名 = $_.Value } } |
        Export-Csv -Path $MapFile -NoTypeInformation -Encoding UTF8
}

# ==================================================================
# 2b. コーディング体験の差し替え（D だけ）
#     答え・空欄の元は、作品の中の CodingFiles\answer・CodingFiles\blank（UnityExamD に入れてある）
# ==================================================================

# 空白と改行を除いた中身（打っていないかを、空白の違いに左右されずに比べるため）
function Get-CodeKey([string]$Path) {
    if (-not (Test-Path $Path)) { return $null }
    return ([IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8) -replace '\s', '')
}

# 体験のスクリプトを答えに差し替える。生徒が打ったものは CodingFiles\生徒が打ったもの に残す。
# ファイルの日付は元のままにする（作品の名前に使う「最後に保存した日」が変わらないように）
function Use-Answer([string]$ProjectPath, [string]$File) {
    $dst = Join-Path $ProjectPath "Assets\Script\$File"
    $ans = Join-Path $ProjectPath "CodingFiles\answer\$File"
    if (-not (Test-Path $ans) -or -not (Test-Path $dst)) { return $false }
    $keep = Join-Path $ProjectPath 'CodingFiles\生徒が打ったもの'
    New-Item -ItemType Directory -Force -Path $keep | Out-Null
    $bak = Join-Path $keep $File
    if (-not (Test-Path $bak)) { Copy-Item $dst $bak -Force }   # 最初の 1 回（生徒が打ったまま）だけ残す
    $time = (Get-Item $dst).LastWriteTime
    Copy-Item $ans $dst -Force
    (Get-Item $dst).LastWriteTime = $time
    return $true
}

# 空欄のまま（何も打っていない）の体験を答えに差し替える。差し替えた体験の名前を返す
function Repair-BlankCode([string]$ProjectPath) {
    $fixed = @()
    foreach ($f in $CodingFiles.Keys) {
        $blank = Get-CodeKey (Join-Path $ProjectPath "CodingFiles\blank\$f")
        $now   = Get-CodeKey (Join-Path $ProjectPath "Assets\Script\$f")
        if ($blank -and $now -and $blank -eq $now) {
            if (Use-Answer $ProjectPath $f) { $fixed += "$($CodingFiles[$f])（空のまま）" }
        }
    }
    return $fixed
}

# Unity のログから、コンパイルの通らなかった体験のスクリプトを探して答えに差し替える。差し替えた体験の名前を返す
# （体験のスクリプト以外でコンパイルが通らないときは、何もしない＝これまでどおり「失敗」になる）
function Repair-ErrorCode([string]$ProjectPath, [string]$LogPath) {
    $fixed = @()
    $text = ''
    try { $text = [IO.File]::ReadAllText($LogPath, [Text.Encoding]::UTF8) } catch { return $fixed }
    foreach ($f in $CodingFiles.Keys) {
        $pat = 'Assets[\\/]Script[\\/]' + [regex]::Escape($f) + '\(\d+,\d+\): error CS'
        if ($text -match $pat) {
            if (Use-Answer $ProjectPath $f) { $fixed += "$($CodingFiles[$f])（打ち間違い）" }
        }
    }
    return $fixed
}

# ==================================================================
# 3. 作品をさがす
# ==================================================================
Title '作品をさがしています'

$targets = @(); $skipped = @()
Get-ChildItem -Path $SrcRoot -Directory -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object {
    $dir = $_; $src = $dir.Name
    if (-not (Test-Path (Join-Path $dir.FullName 'Assets'))) { $skipped += "$src … Unityの作品ではないようです"; return }

    if ($map.Contains($src) -and (Test-Path (Join-Path $OutDir "$($map[$src])\index.html"))) {
        $skipped += "$src … ビルド済みなので飛ばします（$($map[$src])）"; return
    }

    $verFile = Join-Path $dir.FullName 'ProjectSettings\ProjectVersion.txt'
    $ver = $null
    if (Test-Path $verFile) {
        $m = Select-String -Path $verFile -Pattern '^m_EditorVersion:\s*(\S+)' | Select-Object -First 1
        if ($m) { $ver = $m.Matches[0].Groups[1].Value }
    }
    if (-not $ver) { $skipped += "$src … Unityのバージョンが分かりませんでした"; return }

    $hit = $installed | Where-Object { $_.Version -eq $ver } | Select-Object -First 1
    if (-not $hit) { $skipped += "$src … Unity $ver がこのPCに入っていません"; return }

    # WebGL 用の部品が無いと、途中まで進んでから失敗する。始める前に知らせる
    $webgl = Join-Path (Split-Path $hit.Exe -Parent) 'Data\PlaybackEngines\WebGLSupport'
    if (-not (Test-Path $webgl)) {
        $skipped += "$src … Unity $ver に WebGL 用の部品（WebGL Build Support）が入っていません。Unity Hub で追加してください"
        return
    }

    # 名前を決める（前に決めた名前があれば、それを使う）
    if ($map.Contains($src)) {
        $name = $map[$src]
    } else {
        $who = Get-TitleName $dir.FullName
        if ($who) { $who = ($who -replace '^\s*制作\s*[：:]\s*', '').Trim() }
        if (-not $who -or $who -match '^[〇○◯\s]*$') { $who = $src }   # 名前を変えていないときは、集めたときのフォルダ名
        $base = (Get-LastSavedDate $dir.FullName) + '_' + (ConvertTo-SafeName $who)
        $name = $base; $n = 2
        while (($map.Values -contains $name) -or (Test-Path (Join-Path $OutDir $name))) { $name = "${base}_$n"; $n++ }
        $map[$src] = $name
    }

    $targets += [pscustomobject]@{
        Src = $src; Name = $name; Path = $dir.FullName; Version = $ver; Exe = $hit.Exe
        Fixed = @(); AnswerRetried = $false; GeneralRetried = $false; Attempts = 0; LibCopied = $false
    }
}
Save-Map

foreach ($s in $skipped) { Write-Host "  とばす : $s" -ForegroundColor DarkGray }
foreach ($t in $targets) { Good  "  ビルド : $($t.Src)  →  $($t.Name)" }

if ($targets.Count -eq 0) {
    Write-Host ''; Warn '■ ビルドするものがありませんでした'; Write-Host ''
    Write-Host '  ・「作品を入れる」フォルダに作品フォルダが入っていますか？'
    Write-Host '  ・すでに全部ビルド済みかもしれません。'
    Write-Host ''; Read-Host 'Enterキーで閉じます'; exit 0
}

# ==================================================================
# 4. 同時実行数
# ==================================================================
$ramGB = [math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
$cores = (Get-CimInstance Win32_ComputerSystem).NumberOfLogicalProcessors
$autoParallel = [math]::Max(1, [math]::Min([math]::Floor($ramGB / 8), [math]::Floor($cores / 4)))
$parallel = [math]::Max(1, [math]::Min($MaxParallel, $autoParallel))

# 1 件目はゼロから組み立てるので長め、2 件目からは 1 件目の作業記録（Library）を写して使うので短め
$estMin  = 20 + [math]::Ceiling([math]::Max(0, $targets.Count - 1) / $parallel * 6)
$estText = if ($estMin -lt 60) { "$estMin 分" } else { "$([math]::Round($estMin / 60, 1)) 時間" }

Title 'これから始めます'
Write-Host ''
Write-Host "    ビルドする作品   : $($targets.Count) 件"
Write-Host "    同時に処理する数 : $parallel 件"
Write-Host "    かかる時間の目安 : およそ $estText"
Write-Host ''
Warn '  ※ 進み具合はこのあと画面に出ます。'
Warn '  ※ このウィンドウを閉じると、作業中の Unity も止まります（終わるまで閉じないでください）。'
Warn '  ※ パソコンがスリープしないよう電源設定をご確認ください。'
Write-Host ''
$ans = Read-Host '  始めてよければ y を入力して Enter（やめる場合はそのまま Enter）'
if ($ans -ne 'y') { Write-Host '  やめました。'; Read-Host '  Enterキーで閉じます'; exit 0 }

# ==================================================================
# 5. 記録のしくみ（実行ごとに _ログ\<日時> のフォルダを作る）
# ==================================================================
$RunName = (Get-Date).ToString('yyyy-MM-dd_HHmm')
$RunDir  = Join-Path $LogDir $RunName; $k = 2
while (Test-Path $RunDir) { $RunName = "$((Get-Date).ToString('yyyy-MM-dd_HHmm'))_$k"; $RunDir = Join-Path $LogDir $RunName; $k++ }
New-Item -ItemType Directory -Force -Path $RunDir | Out-Null
$RecordFile = Join-Path $RunDir '実行の記録.txt'
$ResultFile = Join-Path $RunDir '結果一覧.csv'

function Write-Record([string]$Msg) {
    try { Add-Content -Path $RecordFile -Value ((Get-Date).ToString('HH:mm:ss') + '  ' + $Msg) -Encoding UTF8 } catch { }
}

$freeGB = '?'
try { $freeGB = [math]::Round((New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($Base))).AvailableFreeSpace / 1GB) } catch { $freeGB = "?（$($_.Exception.Message)）" }
Write-Record "始める  $((Get-Date).ToString('yyyy-MM-dd'))  PC=$env:COMPUTERNAME  メモリ=${ramGB}GB  コア=$cores  空き=${freeGB}GB"
Write-Record "設定  同時=$parallel（上限 $MaxParallel・自動 $autoParallel）  固まった判定=${StallMinutes}分  上限=${LimitMinutes}分  終了待ち=${ExitGraceSec}秒  簡易編集モード切り=$script:NativeReady  窓と連動=$script:JobReady"
Write-Record "Unity  $(($installed | ForEach-Object { $_.Version }) -join ', ')"
foreach ($s in $skipped) { Write-Record "とばす  $s" }
foreach ($t in $targets) { Write-Record "対象  $($t.Src) → $($t.Name)（Unity $($t.Version)・Library $(if (Test-Path (Join-Path $t.Path 'Library')) { 'あり' } else { 'なし' })）" }

# ==================================================================
# 6. ログを読むしくみ・失敗の理由の判定
# ==================================================================

# Unity が開いたままのログを読むため、共有指定で開く
function Read-LogTail {
    param([string]$Path, [int]$Bytes = 6000)
    try {
        $fs = New-Object IO.FileStream($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            $start = [Math]::Max(0, $fs.Length - $Bytes)
            [void]$fs.Seek($start, [IO.SeekOrigin]::Begin)
            $len = [int]($fs.Length - $start)
            if ($len -le 0) { return '' }
            $buf = New-Object byte[] $len
            $read = 0
            while ($read -lt $len) { $r = $fs.Read($buf, $read, $len - $read); if ($r -le 0) { break }; $read += $r }
            return [Text.Encoding]::UTF8.GetString($buf, 0, $read)
        } finally { $fs.Dispose() }
    } catch { return '' }
}

# 前に読んだところから先だけを読み、成功・失敗の印を探す。増えていれば $true
function Read-LogNew($Job) {
    try {
        if (-not (Test-Path $Job.Log)) { return $false }
        $fs = New-Object IO.FileStream($Job.Log, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            $len = $fs.Length
            if ($len -lt $Job.LogPos) { $Job.LogPos = 0 }
            if ($len -eq $Job.LogPos) { return $false }
            $start = [Math]::Max(0, $Job.LogPos - 256)   # 印が読み取りの切れ目にまたがっても見つかるよう、少し戻って読む
            [void]$fs.Seek($start, [IO.SeekOrigin]::Begin)
            $n = [int]($len - $start)
            $buf = New-Object byte[] $n
            $read = 0
            while ($read -lt $n) { $r = $fs.Read($buf, $read, $n - $read); if ($r -le 0) { break }; $read += $r }
            $Job.LogPos = $start + $read
            $text = [Text.Encoding]::UTF8.GetString($buf, 0, $read)
        } finally { $fs.Dispose() }
    } catch { return $false }

    # 印は BatchBuild.cs が出すものと、Unity 自身が出す「Build Finished, Result: ～」の両方を見る
    # （BatchBuild.cs の印が書かれる前に Unity が止まっても、書き出しが終わっていれば拾えるように）
    if (-not $Job.MarkOk -and $text -match '\[ExamDBuild\] 結果=Succeeded|Build Finished, Result: Success\.') { $Job.MarkOk = $true }
    if (-not $Job.MarkNg -and $text -match '\[ExamDBuild\] (結果=(Failed|Cancelled|Unknown)|例外|シーンが1つも)|Build Finished, Result: (Failure|Cancelled)') { $Job.MarkNg = $true }
    $tail = $Job.Tail + $text
    if ($tail.Length -gt 8000) { $tail = $tail.Substring($tail.Length - 8000) }
    $Job.Tail = $tail
    return $true
}

# ログの内容から、いま何をしているかを推定する
function Get-Phase {
    param([string]$Tail)
    if (-not $Tail) { return @{ Text = 'Unityを起動中';        Pct = 3  } }
    if ($Tail -match 'Exiting batchmode|Cleanup mono|Build completed') { return @{ Text = '仕上げ中';           Pct = 97 } }
    if ($Tail -match 'emcc|wasm-ld|Linking|WasmOpt|wasm-opt')          { return @{ Text = 'ブラウザ用に変換中'; Pct = 88 } }
    if ($Tail -match 'il2cpp|IL2CPP|native binary')                    { return @{ Text = 'プログラム変換中';   Pct = 62 } }
    if ($Tail -match 'Compiling shader|shader variants|ShaderCompiler'){ return @{ Text = '画面効果を処理中';   Pct = 50 } }
    if ($Tail -match 'BuildPlayer|Building Player|Bee\b|Tundra')        { return @{ Text = 'ゲームを組み立て中'; Pct = 42 } }
    if ($Tail -match 'Compiling.*Assembly|Script compilation')          { return @{ Text = 'スクリプト確認中';   Pct = 30 } }
    if ($Tail -match 'Import Asset|Importing|Refresh|AssetDatabase')    { return @{ Text = '素材を読み込み中';   Pct = 18 } }
    if ($Tail -match 'Licensing|Initialize engine|Loading GUID')        { return @{ Text = 'Unityを起動中';      Pct = 8  } }
    return @{ Text = '処理中'; Pct = 35 }
}

$ReasonLicense = 'Unity Hub に未ログイン（ライセンスなし）'
$script:NotStarted = 0
# 上から順に調べ、最初に当たったものを理由にする。Retry は、自動でやり直す意味があるか
# ライセンス以外の文言は、Unity が出すエラー文の知識から書いたもので、実物の失敗ログではまだ確かめていない（2026-11-10 の記録）
$FailRules = @(
    @{ P = 'No valid Unity Editor license found'
       R = $ReasonLicense; Retry = $false },
    @{ P = 'another Unity instance is running with this project open|Multiple Unity instances cannot open the same project'
       R = 'この作品を、別の Unity が開いたままです'; Retry = $true },
    @{ P = 'build target was unsupported|Switching to WebGL.{0,40}is disabled|WebGL.{0,40}(is not installed|not supported)'
       R = 'この版の Unity に WebGL 用の部品が入っていません'; Retry = $false },
    @{ P = 'error CS\d{4}|Scripts have compiler errors|executeMethod class .{0,60}could not be found'
       R = '作品のスクリプトにエラーがあります（作品側の問題）'; Retry = $false },
    @{ P = '\[ExamDBuild\] シーンが1つも'
       R = '作品の中にシーンが見つかりません（作品側の問題）'; Retry = $false },
    @{ P = 'There is not enough space on the disk|No space left on device|Disk full|ディスクに十分な空き領域'
       R = 'ディスクの空き容量が足りません'; Retry = $false },
    @{ P = 'PathTooLongException|path, file name, or both are too long|path is too long'
       R = 'フォルダの場所が深すぎます（ツール一式を C:\ の直下など浅い場所に移してください）'; Retry = $false },
    @{ P = 'OutOfMemoryException|out of memory|Could not allocate memory|bad_alloc'
       R = 'メモリが足りません'; Retry = $true },
    @{ P = 'An error occurred while resolving packages'
       R = '作品が使う追加部品（パッケージ）を取得できません（ネット接続を確認してください）'; Retry = $true }
)
$HintPattern = 'error CS\d{4}|\[ExamDBuild\] (例外|シーンが|結果=)|Error building Player|Build Finished, Result: Failure|No valid Unity Editor license|another Unity instance|Exception:'

# ログの最後の、意味のある行（固まったときに、どこで止まったかを知るため）
function Get-LastLines([string]$Text, [int]$Count = 3) {
    return @($Text -split "`r?`n" | ForEach-Object { $_.Trim() } |
             Where-Object { $_ -and $_ -notmatch '^##utp' } |
             Select-Object -Last $Count |
             ForEach-Object { if ($_.Length -gt 160) { $_.Substring(0, 160) + '..' } else { $_ } })
}

function Get-FailReason([string]$Path) {
    $text = Read-LogTail $Path 50000000
    $reason = ''; $retry = $true
    foreach ($r in $FailRules) { if ($text -match $r.P) { $reason = $r.R; $retry = $r.Retry; break } }
    if (-not $reason) {
        $reason = if ($text) { '理由を自動で判定できませんでした（実行の記録とログを担当者に渡してください）' }
                  else       { 'ログが残っていません（Unity が起動できなかった可能性があります）' }
    }
    $hints = @($text -split "`r?`n" | Where-Object { $_ -match $HintPattern } |
               ForEach-Object { $s = $_.Trim(); if ($s.Length -gt 160) { $s.Substring(0, 160) + '..' } else { $s } } |
               Select-Object -Unique -First 3)
    return [pscustomobject]@{ Reason = $reason; Retry = $retry; Hints = $hints; Last = @(Get-LastLines $text) }
}

# ==================================================================
# 7. 画面の表示（日本語は半角 2 文字分の幅で数え、窓からはみ出さないように描く）
# ==================================================================
function Get-CharWidth([int]$c) {
    if ($c -ge 0xDC00 -and $c -le 0xDFFF) { return 0 }   # 絵文字などの後ろ半分
    if ($c -lt 0x1100) {
        if ($c -in 0xA7, 0xA8, 0xB0, 0xB1, 0xB4, 0xB6, 0xD7, 0xF7) { return 2 }   # § ° ± × ÷ など（日本語の窓では全角の幅）
        return 1
    }
    if (($c -le 0x115F) -or ($c -ge 0x2010 -and $c -le 0x27BF) -or ($c -ge 0x2E80 -and $c -le 0xA4CF) -or
        ($c -ge 0xAC00 -and $c -le 0xD7A3) -or ($c -ge 0xD800 -and $c -le 0xDBFF) -or ($c -ge 0xF900 -and $c -le 0xFAFF) -or
        ($c -ge 0xFE30 -and $c -le 0xFE4F) -or ($c -ge 0xFF00 -and $c -le 0xFF60) -or ($c -ge 0xFFE0 -and $c -le 0xFFE6)) { return 2 }
    return 1
}

# 決まった幅に切りそろえる（長ければ切り、短ければ空白で埋める）
function Format-Cell([string]$Text, [int]$Width) {
    $sb = New-Object System.Text.StringBuilder
    $w = 0
    foreach ($ch in $Text.ToCharArray()) {
        $cw = Get-CharWidth ([int]$ch)
        if ($w + $cw -gt $Width) { break }
        [void]$sb.Append($ch); $w += $cw
    }
    if ($w -lt $Width) { [void]$sb.Append(' ' * ($Width - $w)) }
    return $sb.ToString()
}

function Get-WindowSize {
    $w = 79; $h = 40
    try { $w = [Math]::Max(40, [Console]::WindowWidth - 1); $h = [Math]::Max(12, [Console]::WindowHeight - 1) } catch { }
    return @{ W = $w; H = $h }
}

$script:LastSize = ''
function Render([string[]]$Lines) {
    $size = Get-WindowSize
    $key = "$($size.W)x$($size.H)"
    if ($key -ne $script:LastSize) { try { [Console]::Clear() } catch { }; $script:LastSize = $key }   # 窓の大きさが変わったら描き直す
    $sb = New-Object System.Text.StringBuilder
    for ($i = 0; $i -lt $size.H; $i++) {
        $l = ''
        if ($i -lt $Lines.Count) { $l = $Lines[$i] }
        [void]$sb.Append((Format-Cell $l $size.W))
        if ($i -lt $size.H - 1) { [void]$sb.Append("`r`n") }   # 最後の行で改行しない（画面が上に流れないように）
    }
    try { [Console]::SetCursorPosition(0, 0) } catch { }
    [Console]::Write($sb.ToString())
}

# 分単位の時間（切り捨て）。残り時間の目安や、終わったものの所要時間に使う
function Format-Span([double]$Minutes) {
    $m = [int][math]::Floor([math]::Max(0.0, $Minutes))
    if ($m -lt 60) { return ('{0}分' -f $m) }
    return ('{0}時間{1}分' -f [int][math]::Floor($m / 60), ($m % 60))
}

# 秒まで出す時間（切り捨て）。経過の時間に使う（描き直すたびに数字が進み、動いていると分かるように）
function Format-Clock([double]$Minutes) {
    $sec = [int][math]::Floor([math]::Max(0.0, $Minutes) * 60)
    $h = [int][math]::Floor($sec / 3600); $m = [int][math]::Floor(($sec % 3600) / 60); $s = $sec % 60
    if ($h -gt 0) { return ('{0}時間{1:D2}分{2:D2}秒' -f $h, $m, $s) }
    return ('{0}分{1:D2}秒' -f $m, $s)
}

function Get-Bar {
    param([int]$Pct, [int]$Width = 34)
    $Pct = [Math]::Max(0, [Math]::Min(100, $Pct))
    $fill = [int][Math]::Round($Width * $Pct / 100)
    return '[' + ('=' * $fill) + ('.' * ($Width - $fill)) + ']'
}

# ==================================================================
# 8. ビルド
# ==================================================================
$swAll      = [Diagnostics.Stopwatch]::StartNew()
$running    = New-Object System.Collections.ArrayList
$results    = New-Object System.Collections.ArrayList
$queue      = [System.Collections.Queue]::new(@($targets))
$retryQueue = New-Object System.Collections.Queue
$total      = $targets.Count
$script:Seed    = $null    # 書き出しに成功した作品（その Library を、Library の無い作品へ写す）
$script:Note    = ''       # いまの補足（Library を写している、など）
$script:Limit   = $parallel
$script:Stage   = ''
$script:LastCpu = [datetime]::MinValue

Clear-Host
try { [Console]::CursorVisible = $false } catch { }

function Save-Results {
    try {
        $results | Sort-Object 作品名 |
            Select-Object 作品名, 元のフォルダ, 結果, 回数, 所要分, 終わり方, 理由, 手がかり, 答えに差し替え, ログ |
            Export-Csv -Path $ResultFile -NoTypeInformation -Encoding UTF8
    } catch { }
}

function Draw {
    $size = Get-WindowSize
    $doneCount = $results.Count
    $okCount   = @($results | Where-Object { $_.結果 -eq '成功' }).Count
    $ngCount   = $doneCount - $okCount

    # 全体の進み具合（実行中の分も部分的に足す）
    $partial = 0.0
    foreach ($j in $running) { $partial += ($j.Pct / 100.0) }
    $overall = [int][Math]::Min(100, (($doneCount + $partial) / $total * 100))

    # 残り時間の見積もり（2 件目からの平均を使う。まだ無ければ 6 分）
    $avg = 6.0
    $fin = @($results | Select-Object -Skip 1 | Where-Object { $_.所要分 -gt 0 })
    if ($fin.Count -gt 0) { $avg = ($fin | Measure-Object -Property 所要分 -Average).Average }
    $remainItems = $queue.Count + $retryQueue.Count + $running.Count
    $runSum = 0.0
    foreach ($j in $running) { $runSum += $j.Elapsed }
    $etaMin = [Math]::Max(0, ($remainItems * $avg / $script:Limit) - ($runSum / [Math]::Max(1, $script:Limit)))
    if ($doneCount -eq 0) {
        # 1 件目はゼロから組み立てるので 20 分と見て、残りはそのあとに数える
        $firstElapsed = 0.0
        foreach ($j in $running) { if ($j.Elapsed -gt $firstElapsed) { $firstElapsed = $j.Elapsed } }
        $etaMin = [Math]::Max(1, 20 - $firstElapsed) + [Math]::Ceiling([Math]::Max(0, $total - 1) / $script:Limit) * $avg
    }

    $sep = '  ' + ('-' * 64)
    $L = New-Object System.Collections.ArrayList
    [void]$L.Add('')
    [void]$L.Add('  ビルド中 － この窓を閉じると、作業中の Unity も止まります')
    [void]$L.Add($sep)
    [void]$L.Add(('   全体 {0} {1,3}%   終わった {2}/{3} 件（成功 {4}・失敗 {5}）' -f (Get-Bar $overall 30), $overall, $doneCount, $total, $okCount, $ngCount))
    [void]$L.Add(('   経過 {0}   のこり およそ {1}   同時に {2} 件まで' -f (Format-Clock $swAll.Elapsed.TotalMinutes), (Format-Span $etaMin), $script:Limit))
    if ($script:Stage) { [void]$L.Add("   $($script:Stage)") }
    [void]$L.Add($sep)

    if ($script:Note) { [void]$L.Add("   $($script:Note)") }
    foreach ($j in ($running | Sort-Object Name)) {
        $nm = $j.Name
        if ($j.Target.Attempts -gt 1) { $nm += "（$($j.Target.Attempts)回目）" }
        # Unity の様子（ログか CPU が最後に動いてからの時間）。2 分を超えたら「動きなし」
        if ($j.Quiet -ge 2) { $act = "動きなし $([int][math]::Floor($j.Quiet))分" }
        else                { $act = "最後の動き $([int][math]::Floor($j.Quiet * 60))秒前" }
        # 長さが変わる「いま何をしているか」は最後に置く（窓が狭いときは、ここが切れる）
        [void]$L.Add(('   作業中  {0} {1} {2,3}%  {3}  {4}  {5}' -f (Format-Cell $nm 28), (Get-Bar $j.Pct 14), $j.Pct, (Format-Cell (Format-Clock $j.Elapsed) 12), (Format-Cell $act 18), $j.Phase))
    }
    if ($running.Count -eq 0 -and -not $script:Note) { [void]$L.Add('   （準備中）') }
    if ($queue.Count -gt 0)      { [void]$L.Add("   順番待ち    $($queue.Count) 件") }
    if ($retryQueue.Count -gt 0) { [void]$L.Add("   やり直し待ち $($retryQueue.Count) 件（最後に 1 件ずつやり直します）") }
    [void]$L.Add($sep)

    # 終わったもの（窓に入るだけ、新しい順に）
    $room = $size.H - $L.Count - 4
    if ($doneCount -eq 0) {
        [void]$L.Add('   終わったもの（まだありません）')
    } else {
        $showN = [Math]::Max(1, [Math]::Min($doneCount, $room))
        if ($showN -lt $doneCount) { $showN = [Math]::Max(1, $showN - 1) }
        $recent = @($results | Select-Object -Last $showN)
        [array]::Reverse($recent)
        foreach ($r in $recent) {
            $row = ('   {0}    {1} {2}' -f $r.結果, (Format-Cell $r.作品名 28), (Format-Span $r.所要分))
            if ($r.結果 -eq '成功') { if ($r.回数 -gt 1) { $row += "（$($r.回数)回目で成功）" } }
            else { $row += "  $($r.理由)" }
            [void]$L.Add($row)
        }
        if ($showN -lt $doneCount) { [void]$L.Add("   ほか $($doneCount - $showN) 件（結果一覧.csv に全部あります）") }
    }
    [void]$L.Add($sep)
    [void]$L.Add("   記録の場所: 完成したゲーム\_ログ\$RunName")

    Render $L.ToArray()
}

# Unity とその子のプロセスの CPU 時間を足して、動いているかを見る（30 秒ごと）
# 1 件目のプログラム変換中はログが 10 分以上止まることがあるので、ログだけでは「固まった」と決めない
function Update-Cpu {
    try {
        $all = @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, KernelModeTime, UserModeTime -ErrorAction Stop)
    } catch { return }
    $kids = @{}; $cpu = @{}
    foreach ($p in $all) {
        $pp = [int]$p.ParentProcessId; $id = [int]$p.ProcessId
        if (-not $kids.ContainsKey($pp)) { $kids[$pp] = New-Object System.Collections.ArrayList }
        [void]$kids[$pp].Add($id)
        $cpu[$id] = ([double]$p.KernelModeTime + [double]$p.UserModeTime) / 1e7
    }
    foreach ($j in $running) {
        $sum = 0.0; $seen = @{}
        $stack = New-Object System.Collections.Stack
        $stack.Push([int]$j.Proc.Id)
        while ($stack.Count -gt 0) {
            $id = $stack.Pop()
            if ($seen.ContainsKey($id)) { continue }
            $seen[$id] = $true
            if ($cpu.ContainsKey($id)) { $sum += $cpu[$id] }
            if ($kids.ContainsKey($id)) { foreach ($c in $kids[$id]) { if ($c -ne $id) { $stack.Push($c) } } }
        }
        if ([Math]::Abs($sum - $j.CpuSum) -ge 1.0) { $j.LastActive = Get-Date }
        $j.CpuSum = $sum
    }
}

# 1 回の挑戦が終わったときの片付けと記録
#   How: exited = Unity が自分で終わった / success-hang = 成功の印のあと終わらないので止めた /
#        fail-hang = 失敗の印のあと終わらないので止めた / stall = 固まったので止めた / limit = 時間切れで止めた
function Complete-Attempt($Job, [string]$How) {
    $Job.SW.Stop()
    if ($How -ne 'exited') {
        Stop-Tree ([int]$Job.Proc.Id)
        try { [void]$Job.Proc.WaitForExit(15000) } catch { }
    }
    [void](Read-LogNew $Job)
    $t     = $Job.Target
    $mins  = [math]::Round($Job.SW.Elapsed.TotalMinutes, 1)
    $code  = $null
    if ($How -eq 'exited') { try { $code = $Job.Proc.ExitCode } catch { } }
    $codeText = if ($null -eq $code) { '-' } else { "$code" }
    $final = Join-Path $OutDir $Job.Name

    # 成功かどうか: ログの成功の印（または終了コード 0）と、index.html がそろっていれば成功
    $hasIndex = Test-Path (Join-Path $Job.Tmp 'index.html')
    $ok = $hasIndex -and ($Job.MarkOk -or ($How -eq 'exited' -and $code -eq 0))

    $endText = switch ($How) {
        'exited'       { if ($null -ne $code -and $code -ne 0) { "Unity が終了（終了コード $code）" } else { 'Unity が自分で終了' } }
        'success-hang' { "成功の印のあと ${ExitGraceSec}秒 たっても Unity が終わらないので、ツールが止めた" }
        'fail-hang'    { "失敗の印のあと ${ExitGraceSec}秒 たっても Unity が終わらないので、ツールが止めた" }
        'stall'        { "${StallMinutes}分間 ログも CPU も動かないので、ツールが止めた" }
        'limit'        { "${LimitMinutes}分を超えたので、ツールが止めた" }
        default        { $How }
    }

    $reason = ''; $hints = @(); $retry = $true
    if ($ok) {
        # 「WebGL」という名前で書き出したものを、作品の名前のフォルダへ移す（中のファイル名は WebGL.* のまま）
        try {
            if (Test-Path $final) { Remove-Item $final -Recurse -Force }
            Move-Item $Job.Tmp $final
            Remove-Item (Split-Path $Job.Tmp -Parent) -Recurse -Force -ErrorAction SilentlyContinue
        } catch {
            $ok = $false
            $reason = 'できたゲームを「完成したゲーム」へ移せませんでした（そのフォルダを開いていませんか）'
            $hints = @("$($_.Exception.Message)")
        }
    } else {
        $fr = Get-FailReason $Job.Log
        $reason = $fr.Reason; $retry = $fr.Retry; $hints = @($fr.Hints)
        if ($How -eq 'stall') { $reason = "固まった（${StallMinutes}分間 動きなし）ため、ツールが止めました"; $retry = $true }
        if ($How -eq 'limit') { $reason = "時間切れ（${LimitMinutes}分）のため、ツールが止めました"; $retry = $true }
        if ($How -eq 'stall' -or $How -eq 'limit' -or $fr.Hints.Count -eq 0) {
            $hints = @($hints) + @($fr.Last | ForEach-Object { "最後のログ: $_" })
        }
    }

    Write-Record ("終わり  {0}  {1}回目  {2}  {3}分  終わり方={4}  終了コード={5}  成功の印={6}  index.html={7}" -f `
        $Job.Name, $t.Attempts, $(if ($ok) { '成功' } else { '失敗' }), $mins, $endText, $codeText, $Job.MarkOk, $hasIndex)
    if (-not $ok) {
        Write-Record "        理由: $reason"
        foreach ($h in $hints) { Write-Record "        $h" }
    }

    [void]$running.Remove($Job)

    # コンパイルが通らなかったのが体験のスクリプトなら、答えに差し替えて、すぐにもう 1 回ビルドし直す
    if (-not $ok -and -not $t.AnswerRetried) {
        $fix = @(Repair-ErrorCode $t.Path $Job.Log)
        if ($fix.Count -gt 0) {
            $t.Fixed = @($t.Fixed) + $fix
            $t.AnswerRetried = $true
            Write-Record "        → 答えに差し替えて、もう一度ビルドします（$($fix -join '、')）"
            $queue.Enqueue($t)
            return
        }
    }

    # この道具が写した Library は、容量を空けるため消す（写し元の作品の分は残す）
    if ($ok -and -not $script:Seed) { $script:Seed = $t.Path }
    if ($t.LibCopied -and $t.Path -ne $script:Seed) {
        $lib = Join-Path $t.Path 'Library'
        if (Remove-Folder $lib) { $t.LibCopied = $false }
        else { Write-Record "        写した Library を消しきれませんでした（手で消してください）: $lib" }
    }

    # ライセンスが無いと残りも必ず同じ理由で失敗するので、始めない
    if (-not $ok -and $reason -eq $ReasonLicense) {
        $script:NotStarted += $queue.Count + $retryQueue.Count
        $queue.Clear(); $retryQueue.Clear()
        Write-Record '        → ライセンスが無いので、残りの作品は始めません'
    }
    # それ以外の失敗は、全部終わったあとに 1 回だけやり直す（同時に動かす数を 1 にして）
    elseif (-not $ok -and $retry -and -not $t.GeneralRetried) {
        $t.GeneralRetried = $true
        $retryQueue.Enqueue($t)
        Write-Record '        → 最後にもう一度やり直します'
        return
    }

    [void]$results.Add([pscustomobject]@{
        作品名         = $Job.Name
        元のフォルダ   = $Job.Src
        結果           = $(if ($ok) { '成功' } else { '失敗' })
        回数           = $t.Attempts
        所要分         = $mins
        終わり方       = $endText
        理由           = $reason
        手がかり       = ($hints -join ' / ')
        答えに差し替え = (@($t.Fixed) -join '、')
        ログ           = $Job.Log
        Hints          = $hints
    })
    Save-Results
}

# 動いている Unity を見回る。終わったもの・止めるべきものを片付ける
function Watch-Jobs {
    $now = Get-Date
    if (($now - $script:LastCpu).TotalSeconds -ge 30) { Update-Cpu; $script:LastCpu = $now }
    foreach ($job in @($running)) {
        if (Read-LogNew $job) { $job.LastActive = $now }
        $job.Elapsed = $job.SW.Elapsed.TotalMinutes
        $job.Quiet   = ($now - $job.LastActive).TotalMinutes
        $ph = Get-Phase $job.Tail
        if ($ph.Pct -gt $job.Pct) { $job.Pct = $ph.Pct }   # 進捗は戻さない（見た目の安心のため）
        $job.Phase = $ph.Text

        if ($job.Proc.HasExited) { Complete-Attempt $job 'exited'; continue }

        if ($job.MarkOk -or $job.MarkNg) {
            if ($null -eq $job.MarkAt) { $job.MarkAt = $now }
            if ($job.MarkOk) { $job.Phase = '仕上げ中（書き出しは終わりました）'; $job.Pct = 99 }
            if (($now - $job.MarkAt).TotalSeconds -ge $ExitGraceSec) {
                if ($job.MarkOk) { Complete-Attempt $job 'success-hang' } else { Complete-Attempt $job 'fail-hang' }
            }
            continue
        }
        if ($job.Quiet -ge $StallMinutes)   { Complete-Attempt $job 'stall'; continue }
        if ($job.Elapsed -ge $LimitMinutes) { Complete-Attempt $job 'limit'; continue }
    }
}

# 空きができるまで（All なら全部終わるまで）待つ
function Wait-Slot([switch]$All) {
    while ($true) {
        Watch-Jobs
        Draw
        # All のときも、答えに差し替えた作品が順番待ちに戻ってきたら、全部を待たずに抜けて始める
        $busy = if ($All) { $running.Count -gt 0 -and $queue.Count -eq 0 } else { $running.Count -ge $script:Limit }
        if (-not $busy) { break }
        Start-Sleep -Seconds 3
    }
}

# 写し元（書き出しに成功した作品）ができるまで待つ。動いているものが無くなったら、あきらめて進む
function Wait-Seed {
    while (-not $script:Seed -and $running.Count -gt 0) {
        $script:Note = '1 件目が終わるのを待っています（終わったら、その作業記録を写して速く進めます）'
        Watch-Jobs
        Draw
        Start-Sleep -Seconds 3
    }
    $script:Note = ''
}

function Start-Attempt($T, [bool]$Copied) {
    $T.Attempts++
    if ($Copied) { $T.LibCopied = $true }   # この道具が Library を写した（やり直しの回でも、成功したら消すため覚えておく）
    $tmp = Join-Path $WorkDir "$($T.Name)\WebGL"
    $logName = if ($T.Attempts -eq 1) { "$($T.Name).log" } else { "$($T.Name)_$($T.Attempts)回目.log" }
    $log = Join-Path $RunDir $logName
    if (Test-Path (Split-Path $tmp -Parent)) { Remove-Item (Split-Path $tmp -Parent) -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null

    # 空欄のまま（何も打っていない）の体験は、ビルドの前に答えに差し替える
    $blankFix = @(Repair-BlankCode $T.Path)
    if ($blankFix.Count -gt 0) { $T.Fixed = @($T.Fixed) + $blankFix; Write-Record "差し替え  $($T.Name)  $($blankFix -join '、')" }

    $inject = Join-Path $T.Path 'Assets\_OCBuild\Editor'
    New-Item -ItemType Directory -Force -Path $inject | Out-Null
    Copy-Item $CsScript (Join-Path $inject 'BatchBuild.cs') -Force

    $unityArgs = @(
        '-batchmode', '-nographics', '-silent-crashes', '-accept-apiupdate',
        '-logFile', "`"$log`"", '-projectPath', "`"$($T.Path)`"",
        '-buildTarget', 'WebGL',
        '-executeMethod', 'BatchBuild.BuildWebGL',
        '-outputPath', "`"$tmp`""
    )
    $proc = Start-Process -FilePath $T.Exe -ArgumentList $unityArgs -PassThru -WindowStyle Hidden
    $handle = $proc.Handle   # 手元に持っておく（終了コードを確実に読むため）
    $inJob = $false
    if ($script:JobReady) { try { $inJob = [ExamBuildNative]::AddProcess($handle) } catch { } }
    Write-Record "開始  $($T.Name)  $($T.Attempts)回目  PID=$($proc.Id)  Library写し=$Copied  窓と連動=$inJob  ログ=$logName"

    [void]$running.Add([pscustomobject]@{
        Name = $T.Name; Src = $T.Src; Path = $T.Path; Proc = $proc; SW = [Diagnostics.Stopwatch]::StartNew()
        Tmp = $tmp; Log = $log; CopiedLibrary = $Copied; Target = $T
        Pct = 1; Phase = 'Unityを起動中'; Elapsed = 0.0; Quiet = 0.0
        LogPos = 0L; Tail = ''; MarkOk = $false; MarkNg = $false; MarkAt = $null
        LastActive = Get-Date; CpuSum = 0.0
    })
}

$finishedNormally = $false
try {
    while ($true) {
        while ($queue.Count -gt 0) {
            Wait-Slot
            if ($queue.Count -eq 0) { break }   # ライセンスなしで残りを取りやめた場合

            $t = $queue.Peek()
            $copied = $false
            if (-not (Test-Path (Join-Path $t.Path 'Library'))) {
                Wait-Seed
                if ($queue.Count -eq 0) { break }
                if ($script:Seed) {
                    $script:Note = "$($t.Name) … 作業記録（Library）を写しています（30秒ほど）"
                    Draw
                    $null = & robocopy (Join-Path $script:Seed 'Library') (Join-Path $t.Path 'Library') /E /MT:8 /R:1 /W:1 /NFL /NDL /NJH /NJS /NP
                    $copied = ($LASTEXITCODE -lt 8)
                    $script:Note = ''
                }
            }
            [void]$queue.Dequeue()
            Start-Attempt $t $copied
            Draw
        }

        Wait-Slot -All
        if ($queue.Count -gt 0) { continue }   # 答えに差し替えて並べ直した分

        if ($retryQueue.Count -gt 0) {
            $script:Limit = 1
            $script:Stage = 'いまは、失敗した作品を 1 件ずつやり直しています'
            Write-Record "やり直し  $($retryQueue.Count) 件を 1 件ずつ始めます"
            while ($retryQueue.Count -gt 0) { $queue.Enqueue($retryQueue.Dequeue()) }
            continue
        }
        break
    }
    $finishedNormally = $true
}
finally {
    # Ctrl+C などで途中で止めたときも、作業中の Unity を止めて記録する
    if (-not $finishedNormally) {
        foreach ($j in @($running)) { Stop-Tree ([int]$j.Proc.Id); Write-Record "中断  $($j.Name) の Unity を止めました" }
        Write-Record '中断  途中で止められました'
    }
    try { [Console]::CursorVisible = $true } catch { }
    if ($script:NativeReady) { try { [ExamBuildNative]::RestoreConsole() } catch { } }
}
$swAll.Stop()
Remove-Item $WorkDir -Recurse -Force -ErrorAction SilentlyContinue

# ==================================================================
# 9. 結果
# ==================================================================
$okList    = @($results | Where-Object { $_.結果 -eq '成功' })
$failList  = @($results | Where-Object { $_.結果 -eq '失敗' })
$licList   = @($failList | Where-Object { $_.理由 -eq $ReasonLicense })
$otherFail = @($failList | Where-Object { $_.理由 -ne $ReasonLicense })
$stopped   = @($okList | Where-Object { $_.終わり方 -like '*ツールが止めた*' })

Save-Results
Write-Record ("終わり  成功 {0} 件・失敗 {1} 件・始めなかった {2} 件  {3}" -f $okList.Count, $failList.Count, $script:NotStarted, (Format-Span $swAll.Elapsed.TotalMinutes))

Clear-Host
Title '終わりました'
Write-Host ''
Write-Host "    成功 : $($okList.Count) 件"
Write-Host "    失敗 : $($failList.Count) 件"
Write-Host "    時間 : $(Format-Span $swAll.Elapsed.TotalMinutes)"
Write-Host ''

if ($okList.Count -gt 0) {
    Write-Host '  できた作品:'
    foreach ($r in $okList) {
        $extra = ''
        if ($r.回数 -gt 1) { $extra = "  （$($r.回数) 回目で成功）" }
        Write-Host "    ・$($r.作品名)   （元: $($r.元のフォルダ)）$extra"
    }
    Write-Host ''
}
if ($stopped.Count -gt 0) {
    Warn '書き出しは終わったのに Unity が自分で終わらず、ツールが止めた作品（ゲームはできています）:'
    $stopped | ForEach-Object { Write-Host "    ・$($_.作品名)" }
    Write-Host ''
}
if ($licList.Count -gt 0) {
    Bad '■ Unity Hub にログインできていません'
    Write-Host '  Unity のライセンスが有効になっていないため、ビルドを始められませんでした。'
    Write-Host '  作品やこのツールの問題ではありません。次の順に直してください。'
    Write-Host '    1) Unity Hub を開いて、Unity のアカウントでログインする'
    Write-Host '    2) Unity Hub の歯車（設定）→「ライセンス」で、'
    Write-Host '       無料の Personal ライセンスを追加する'
    Write-Host '    3) もう一度「1_ビルド開始」をダブルクリックする'
    Write-Host '  この理由で失敗したもの:'
    $licList | ForEach-Object { Write-Host "    ・$($_.作品名)" }
    if ($script:NotStarted -gt 0) {
        Write-Host "  （残りの $($script:NotStarted) 件は、同じ理由で失敗するので始めていません）"
    }
    Write-Host ''
}
if ($otherFail.Count -gt 0) {
    Warn '失敗したもの（自動でやり直しても、うまくいかなかったもの）:'
    foreach ($f in $otherFail) {
        Write-Host ''
        Write-Host "    ・$($f.作品名)   （元: $($f.元のフォルダ)・$($f.回数) 回やった）"
        Write-Host "        理由: $($f.理由)" -ForegroundColor Yellow
        foreach ($h in $f.Hints) { Write-Host "        $h" -ForegroundColor DarkGray }
    }
    Write-Host ''
    Write-Host '  もう一度このファイルを実行すると、失敗した分だけやり直します。'
    Write-Host '  それでもダメなら、次の「記録」のフォルダを担当者に渡してください。'
    Write-Host ''
}
$fixList = @($results | Where-Object { $_.答えに差し替え })
if ($fixList.Count -gt 0) {
    Warn 'コーディング体験を答えに差し替えてビルドした作品:'
    $fixList | ForEach-Object { Write-Host "    ・$($_.作品名)   $($_.答えに差し替え)" }
    Write-Host '  （生徒が打ったものは、作品フォルダの CodingFiles\生徒が打ったもの に残しています）'
    Write-Host ''
}

Write-Host "  できあがったもの: $OutDir" -ForegroundColor Cyan
Write-Host "  記録（ログ・結果一覧・実行の記録）: $RunDir" -ForegroundColor Cyan
Write-Host '  サーバーには、作品の名前のフォルダをそのまま上げてください（「_ログ」は上げない）。'
Write-Host ''
Write-Host '  中身を見るには「2_ゲームを見る」をダブルクリックしてください。'
Write-Host ''
# 失敗した・ツールが止めたものがあれば、記録のフォルダを開く
if ($failList.Count -gt 0 -or $stopped.Count -gt 0) {
    try { Start-Process explorer.exe $RunDir } catch { }
}
Read-Host 'Enterキーで閉じます'
