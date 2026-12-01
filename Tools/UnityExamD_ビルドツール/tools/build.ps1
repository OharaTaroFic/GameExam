#Requires -Version 5.1
<#
  体験授業（UnityExamD）の作品 まとめてビルド
  ダブルクリック用。引数なしで動きます。
  UnityExamC の道具（Tools\UnityExamC_ビルドツール）を写して、D 用に直したもの（2026-12-01）。
  C との違い: D はコーディング体験（体験①〜③）があるので、空のままの体験と、コンパイルが通らなかった体験を、
  作品の中の CodingFiles\answer の答えに差し替えてからビルドする（生徒が持ち帰るゲームを必ず遊べるようにするため）。
#>

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$ErrorActionPreference = 'Stop'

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

New-Item -ItemType Directory -Force -Path $OutDir, $LogDir, $WorkDir | Out-Null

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

    $targets += [pscustomobject]@{ Src = $src; Name = $name; Path = $dir.FullName; Version = $ver; Exe = $hit.Exe; Fixed = @(); Retried = $false }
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
$parallel = [math]::Max(1, [math]::Min([math]::Floor($ramGB / 8), [math]::Floor($cores / 4)))

# 1 件目はゼロから組み立てるので長め、2 件目からは 1 件目の作業記録（Library）を写して使うので短め
$estMin  = 20 + [math]::Ceiling([math]::Max(0, $targets.Count - 1) / $parallel * 6)
$estText = if ($estMin -lt 60) { "$estMin 分" } else { "$([math]::Round($estMin / 60, 1)) 時間" }

Title 'これから始めます'
Write-Host ''
Write-Host "    ビルドする作品   : $($targets.Count) 件"
Write-Host "    同時に処理する数 : $parallel 件（メモリ ${ramGB}GB から自動判断）"
Write-Host "    かかる時間の目安 : およそ $estText"
Write-Host ''
Warn '  ※ 進み具合はこのあと画面に出ます。'
Warn '  ※ このウィンドウは閉じないでください。'
Warn '  ※ パソコンがスリープしないよう電源設定をご確認ください。'
Write-Host ''
$ans = Read-Host '  始めてよければ y を入力して Enter（やめる場合はそのまま Enter）'
if ($ans -ne 'y') { Write-Host '  やめました。'; Read-Host '  Enterキーで閉じます'; exit 0 }

# ==================================================================
# 5. 進捗表示のしくみ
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
            [void]$fs.Read($buf, 0, $len)
            return [Text.Encoding]::UTF8.GetString($buf)
        } finally { $fs.Dispose() }
    } catch { return '' }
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

function Format-Span([double]$Minutes) {
    if ($Minutes -lt 60) { return ('{0:N0}分' -f $Minutes) }
    return ('{0:N0}時間{1:N0}分' -f [math]::Floor($Minutes / 60), ($Minutes % 60))
}

$script:PrevLines = 0
function Render {
    param([string[]]$Lines)
    $w = 78
    try { $w = [Math]::Max(40, [Console]::WindowWidth - 1) } catch { }
    $out = New-Object System.Text.StringBuilder
    foreach ($l in $Lines) {
        $s = $l
        if ($s.Length -gt $w) { $s = $s.Substring(0, $w) }
        [void]$out.AppendLine($s.PadRight($w))
    }
    # 前回より短くなった分を空行で消す
    for ($i = $Lines.Count; $i -lt $script:PrevLines; $i++) { [void]$out.AppendLine(' ' * $w) }
    $script:PrevLines = $Lines.Count
    try { [Console]::SetCursorPosition(0, 0) } catch { }
    [Console]::Write($out.ToString())
}

function Get-Bar {
    param([int]$Pct, [int]$Width = 34)
    $Pct = [Math]::Max(0, [Math]::Min(100, $Pct))
    $fill = [int][Math]::Round($Width * $Pct / 100)
    return '[' + ('=' * $fill) + ('.' * ($Width - $fill)) + ']'
}

# ==================================================================
# 6. ビルド
# ==================================================================
$swAll   = [Diagnostics.Stopwatch]::StartNew()
$running = New-Object System.Collections.ArrayList
$results = New-Object System.Collections.ArrayList
$queue   = [System.Collections.Queue]::new(@($targets))
$total   = $targets.Count
$script:Seed = $null    # 書き出しに成功した作品（その Library を、Library の無い作品へ写す）
$script:Note = ''       # いまの補足（Library を写している、など）

Clear-Host
try { [Console]::CursorVisible = $false } catch { }

function Draw {
    $doneCount = $results.Count
    $okCount   = @($results | Where-Object { $_.結果 -eq '成功' }).Count
    $ngCount   = $doneCount - $okCount

    # 全体の進み具合（実行中の分も部分的に足す）
    $partial = 0.0
    foreach ($j in $running) { $partial += ($j.Pct / 100.0) }
    $overall = [int](($doneCount + $partial) / $total * 100)

    # 残り時間の見積もり（2 件目からの平均を使う。まだ無ければ 6 分）
    $avg = 6.0
    $fin = @($results | Select-Object -Skip 1 | Where-Object { $_.所要分 -gt 0 })
    if ($fin.Count -gt 0) { $avg = ($fin | Measure-Object -Property 所要分 -Average).Average }
    $remainItems = $queue.Count + $running.Count
    $etaMin = [Math]::Max(0, ($remainItems * $avg / $parallel) - (($running | Measure-Object -Property Elapsed -Sum).Sum / [Math]::Max(1,$parallel)))
    if ($doneCount -eq 0) {
        # 1 件目はゼロから組み立てるので 20 分と見て、残りはそのあとに数える
        $firstElapsed = 0.0
        if ($running.Count -gt 0) { $firstElapsed = ($running | Measure-Object -Property Elapsed -Maximum).Maximum }
        $etaMin = [Math]::Max(1, 20 - $firstElapsed) + [Math]::Ceiling([Math]::Max(0, $total - 1) / $parallel) * $avg
    }

    $L = New-Object System.Collections.ArrayList
    [void]$L.Add('')
    [void]$L.Add('  ビルド中 － このウィンドウは閉じないでください')
    [void]$L.Add('  ' + ('-' * 64))
    [void]$L.Add('')
    [void]$L.Add(('   全体  {0} {1,3}%    完了 {2}/{3} 件' -f (Get-Bar $overall), $overall, $doneCount, $total))
    [void]$L.Add('')
    [void]$L.Add(('   経過 {0}   のこり およそ {1}   成功 {2} / 失敗 {3}' -f `
        (Format-Span $swAll.Elapsed.TotalMinutes), (Format-Span $etaMin), $okCount, $ngCount))
    [void]$L.Add('')
    [void]$L.Add('  ' + ('-' * 64))
    [void]$L.Add('   いま作業しているもの')
    [void]$L.Add('')

    if ($script:Note) { [void]$L.Add("     $($script:Note)"); [void]$L.Add('') }
    if ($running.Count -eq 0) {
        if (-not $script:Note) { [void]$L.Add('     （準備中）') }
    } else {
        foreach ($j in ($running | Sort-Object Name)) {
            $nm = $j.Name
            if ($nm.Length -gt 18) { $nm = $nm.Substring(0, 17) + '…' }
            [void]$L.Add(('     {0,-19} {1} {2,3}%' -f $nm, (Get-Bar $j.Pct 20), $j.Pct))
            [void]$L.Add(('     {0,-19}   {1}   経過{2:N0}分   ログ更新 {3}秒前' -f `
                '', $j.Phase, $j.Elapsed, $j.Quiet))
            [void]$L.Add('')
        }
    }

    [void]$L.Add('  ' + ('-' * 64))
    [void]$L.Add('   終わったもの' + $(if ($doneCount -eq 0) { '  （まだありません）' } else { "  （$doneCount 件）" }))
    [void]$L.Add('')
    $recent = @($results | Select-Object -Last 8)
    foreach ($r in $recent) {
        $mark = if ($r.結果 -eq '成功') { '○' } else { '×' }
        $nm = $r.作品名
        if ($nm.Length -gt 22) { $nm = $nm.Substring(0, 21) + '…' }
        [void]$L.Add(('     {0} {1,-23} {2:N0}分' -f $mark, $nm, $r.所要分))
    }
    if ($doneCount -gt 8) { [void]$L.Add("     … ほか $($doneCount - 8) 件") }
    [void]$L.Add('')
    [void]$L.Add('  ' + ('-' * 64))
    [void]$L.Add('   「ログ更新」の数字が増え続けていても異常ではありません。')
    [void]$L.Add('   1 件目は、プログラム変換中に10分以上無言になることがあります。')
    [void]$L.Add('')

    Render $L.ToArray()
}

function Update-Running {
    foreach ($j in $running) {
        $j.Elapsed = [math]::Round($j.SW.Elapsed.TotalMinutes, 1)
        $tail = Read-LogTail $j.Log
        $ph = Get-Phase $tail
        # 進捗は戻さない（見た目の安心のため）
        if ($ph.Pct -gt $j.Pct) { $j.Pct = $ph.Pct }
        $j.Phase = $ph.Text
        try {
            $j.Quiet = [int]((Get-Date) - (Get-Item $j.Log).LastWriteTime).TotalSeconds
        } catch { $j.Quiet = 0 }
    }
}

# 終わった Unity を片付けて、結果を記録する
function Collect-Finished {
    foreach ($job in @($running | Where-Object { $_.Proc.HasExited })) {
        $job.SW.Stop()
        $final = Join-Path $OutDir $job.Name
        $ok = ($job.Proc.ExitCode -eq 0) -and (Test-Path (Join-Path $job.Tmp 'index.html'))
        if ($ok) {
            # 「WebGL」という名前で書き出したものを、作品の名前のフォルダへ移す（中のファイル名は WebGL.* のまま）
            try {
                if (Test-Path $final) { Remove-Item $final -Recurse -Force }
                Move-Item $job.Tmp $final
                Remove-Item (Split-Path $job.Tmp -Parent) -Recurse -Force -ErrorAction SilentlyContinue
            } catch { $ok = $false }
        }
        # コンパイルが通らなかったのが体験のスクリプトなら、答えに差し替えて、もう 1 回だけビルドし直す
        if (-not $ok -and -not $job.Target.Retried) {
            $fix = @(Repair-ErrorCode $job.Path $job.Log)
            if ($fix.Count -gt 0) {
                $job.Target.Fixed = @($job.Target.Fixed) + $fix
                $job.Target.Retried = $true
                Move-Item $job.Log ($job.Log -replace '\.log$', '_差し替える前.log') -Force -ErrorAction SilentlyContinue
                $queue.Enqueue($job.Target)
                [void]$running.Remove($job)
                continue
            }
        }
        if ($ok -and -not $script:Seed) { $script:Seed = $job.Path }
        # この道具が写した Library は、容量を空けるため消す（写し元の作品の分は残す）
        if ($job.CopiedLibrary -and $job.Path -ne $script:Seed) {
            Remove-Item (Join-Path $job.Path 'Library') -Recurse -Force -ErrorAction SilentlyContinue
        }
        [void]$results.Add([pscustomobject]@{
            作品名     = $job.Name
            元のフォルダ = $job.Src
            結果       = $(if ($ok) { '成功' } else { '失敗' })
            所要分     = [math]::Round($job.SW.Elapsed.TotalMinutes, 1)
            答えに差し替え = (@($job.Target.Fixed) -join '、')
            ログ       = $job.Log
        })
        [void]$running.Remove($job)
    }
}

function Harvest {
    param([switch]$WaitAll)
    do {
        Collect-Finished
        $busy = if ($WaitAll) { $running.Count -gt 0 } else { $running.Count -ge $parallel }
        if ($busy) {
            Update-Running
            Draw
            Start-Sleep -Seconds 3
        }
    } while ($busy)
    Update-Running
    Draw
}

# 写し元（書き出しに成功した作品）ができるまで待つ。動いているものが無くなったら、あきらめて進む
function Wait-Seed {
    while (-not $script:Seed -and $running.Count -gt 0) {
        $script:Note = '1 件目が終わるのを待っています（終わったら、その作業記録を写して速く進めます）'
        Update-Running
        Draw
        Start-Sleep -Seconds 3
        Collect-Finished
    }
    $script:Note = ''
}

# 外側の do は、コンパイルの通らなかった作品を答えに差し替えて並べ直したとき、もう一周するため
do {
while ($queue.Count -gt 0) {
    Harvest

    $t = $queue.Peek()
    $copied = $false
    if (-not (Test-Path (Join-Path $t.Path 'Library'))) {
        Wait-Seed
        if ($script:Seed) {
            $script:Note = "$($t.Name) … 作業記録（Library）を写しています（30秒ほど）"
            Draw
            $null = & robocopy (Join-Path $script:Seed 'Library') (Join-Path $t.Path 'Library') /E /MT:8 /R:1 /W:1 /NFL /NDL /NJH /NJS /NP
            $copied = ($LASTEXITCODE -lt 8)
            $script:Note = ''
        }
    }
    [void]$queue.Dequeue()

    $tmp = Join-Path $WorkDir "$($t.Name)\WebGL"
    $log = Join-Path $LogDir "$($t.Name).log"
    if (Test-Path (Split-Path $tmp -Parent)) { Remove-Item (Split-Path $tmp -Parent) -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null

    # 空欄のまま（何も打っていない）の体験は、ビルドの前に答えに差し替える
    $blankFix = @(Repair-BlankCode $t.Path)
    if ($blankFix.Count -gt 0) { $t.Fixed = @($t.Fixed) + $blankFix }

    $inject = Join-Path $t.Path 'Assets\_OCBuild\Editor'
    New-Item -ItemType Directory -Force -Path $inject | Out-Null
    Copy-Item $CsScript (Join-Path $inject 'BatchBuild.cs') -Force

    $unityArgs = @(
        '-batchmode', '-nographics', '-silent-crashes', '-accept-apiupdate',
        '-logFile', "`"$log`"", '-projectPath', "`"$($t.Path)`"",
        '-buildTarget', 'WebGL',
        '-executeMethod', 'BatchBuild.BuildWebGL',
        '-outputPath', "`"$tmp`""
    )
    $proc = Start-Process -FilePath $t.Exe -ArgumentList $unityArgs -PassThru -WindowStyle Hidden

    [void]$running.Add([pscustomobject]@{
        Name = $t.Name; Src = $t.Src; Path = $t.Path; Proc = $proc; SW = [Diagnostics.Stopwatch]::StartNew()
        Tmp = $tmp; Log = $log; CopiedLibrary = $copied; Target = $t
        Pct = 1; Phase = 'Unityを起動中'; Elapsed = 0.0; Quiet = 0
    })
    Draw
}

Harvest -WaitAll
} while ($queue.Count -gt 0)
$swAll.Stop()
try { [Console]::CursorVisible = $true } catch { }
Remove-Item $WorkDir -Recurse -Force -ErrorAction SilentlyContinue

# ==================================================================
# 7. 結果
# ==================================================================
$okList   = @($results | Where-Object { $_.結果 -eq '成功' })
$failList = @($results | Where-Object { $_.結果 -eq '失敗' })

Clear-Host
$script:PrevLines = 0
Title '終わりました'
Write-Host ''
Write-Host "    成功 : $($okList.Count) 件"
Write-Host "    失敗 : $($failList.Count) 件"
Write-Host "    時間 : $(Format-Span $swAll.Elapsed.TotalMinutes)"
Write-Host ''

if ($okList.Count -gt 0) {
    Write-Host '  できた作品:'
    $okList | ForEach-Object { Write-Host "    ・$($_.作品名)   （元: $($_.元のフォルダ)）" }
    Write-Host ''
}
if ($failList.Count -gt 0) {
    Warn '失敗したもの:'
    $failList | ForEach-Object { Write-Host "    ・$($_.作品名)   （元: $($_.元のフォルダ)）" }
    Write-Host ''
    Write-Host '  もう一度このファイルを実行すると、失敗した分だけやり直します。'
    Write-Host '  それでもダメなら、次のフォルダのログを担当者に渡してください:'
    Write-Host "    $LogDir" -ForegroundColor Cyan
    Write-Host ''
}
$fixList = @($results | Where-Object { $_.答えに差し替え })
if ($fixList.Count -gt 0) {
    Warn 'コーディング体験を答えに差し替えてビルドした作品:'
    $fixList | ForEach-Object { Write-Host "    ・$($_.作品名)   $($_.答えに差し替え)" }
    Write-Host '  （生徒が打ったものは、作品フォルダの CodingFiles\生徒が打ったもの に残しています）'
    Write-Host ''
}

try {
    $results | Sort-Object 作品名 |
        Export-Csv -Path (Join-Path $LogDir '結果一覧.csv') -NoTypeInformation -Encoding UTF8
} catch { }

Write-Host "  できあがったもの: $OutDir" -ForegroundColor Cyan
Write-Host '  サーバーには、作品の名前のフォルダをそのまま上げてください（「_ログ」は上げない）。'
Write-Host ''
Write-Host '  中身を見るには「2_ゲームを見る」をダブルクリックしてください。'
Write-Host ''
Read-Host 'Enterキーで閉じます'
