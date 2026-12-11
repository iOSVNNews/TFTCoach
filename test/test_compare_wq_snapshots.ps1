$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$root = Join-Path ([System.IO.Path]::GetTempPath()) ("TFTWQTest-" + [guid]::NewGuid().ToString('N'))
$beforeDir = Join-Path $root 'before'
$afterDir = Join-Path $root 'after'
$scriptPath = Join-Path $PSScriptRoot 'compare_wq_snapshots.ps1'

try {
    New-Item -ItemType Directory -Path $beforeDir, $afterDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $beforeDir 'same.txt') -Value 'same' -NoNewline
    Set-Content -LiteralPath (Join-Path $afterDir 'same.txt') -Value 'same' -NoNewline
    Set-Content -LiteralPath (Join-Path $beforeDir 'changed.txt') -Value 'old' -NoNewline
    Set-Content -LiteralPath (Join-Path $afterDir 'changed.txt') -Value 'new' -NoNewline
    Set-Content -LiteralPath (Join-Path $beforeDir 'removed.txt') -Value 'gone' -NoNewline
    Set-Content -LiteralPath (Join-Path $afterDir 'added.txt') -Value 'new' -NoNewline

    [System.IO.Compression.ZipFile]::CreateFromDirectory($beforeDir, (Join-Path $root 'before.zip'))
    [System.IO.Compression.ZipFile]::CreateFromDirectory($afterDir, (Join-Path $root 'after.zip'))

    foreach ($kind in @('folders', 'ZIP')) {
        if ($kind -eq 'folders') {
            $before = $beforeDir
            $after = $afterDir
        }
        else {
            $before = Join-Path $root 'before.zip'
            $after = Join-Path $root 'after.zip'
        }
        $report = (& $scriptPath $before $after) -join "`n"
        if ($report -notmatch 'Tệp mới: 1' -or
            $report -notmatch 'Tệp đổi nội dung: 1' -or
            $report -notmatch 'Tệp không còn: 1' -or
            $report -match 'same.txt') {
            throw "So sánh snapshot $kind không đúng:`n$report"
        }
        Write-Output "PASS $kind snapshot comparison"
    }
}
finally {
    $target = [System.IO.Path]::GetFullPath($root)
    $tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd([char[]]@([char]92, [char]47)) + [System.IO.Path]::DirectorySeparatorChar
    if ($target.StartsWith($tempRoot, [System.StringComparison]::OrdinalIgnoreCase) -and
        (Split-Path -Leaf $target).StartsWith('TFTWQTest-')) {
        [System.IO.Directory]::Delete($target, $true)
    }
}
