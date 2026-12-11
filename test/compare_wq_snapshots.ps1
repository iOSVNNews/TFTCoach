param(
    [Parameter(Mandatory = $true, Position = 0)] [string] $Before,
    [Parameter(Mandatory = $true, Position = 1)] [string] $After,
    [int] $MaxPaths = 200
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Get-StreamHash([System.IO.Stream] $Stream) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = $sha.ComputeHash($Stream)
        return [BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $sha.Dispose()
        $Stream.Dispose()
    }
}

function Add-SnapshotEntry($Index, [string] $RelativePath, [long] $Size, [string] $Hash) {
    if ($Index.ContainsKey($RelativePath)) {
        throw "Đường dẫn trùng trong snapshot: $RelativePath"
    }
    $Index.Add($RelativePath, [pscustomobject]@{ Size = $Size; Hash = $Hash })
}

function Get-Snapshot([string] $InputPath) {
    $resolved = (Resolve-Path -LiteralPath $InputPath).Path
    $index = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)

    if (Test-Path -LiteralPath $resolved -PathType Container) {
        $root = (Get-Item -LiteralPath $resolved).FullName.TrimEnd([char[]]@([char]92, [char]47)) + [System.IO.Path]::DirectorySeparatorChar
        Get-ChildItem -LiteralPath $resolved -Recurse -File -Force | ForEach-Object {
            if (($_.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { return }
            $relative = $_.FullName.Substring($root.Length).Replace('\', '/')
            $stream = [System.IO.File]::OpenRead($_.FullName)
            $hash = Get-StreamHash $stream
            Add-SnapshotEntry $index $relative $_.Length $hash
        }
        return ,$index
    }

    if (-not [System.IO.File]::Exists($resolved)) { throw "Không thấy snapshot: $InputPath" }

    try { $archive = [System.IO.Compression.ZipFile]::OpenRead($resolved) }
    catch { throw "Không phải ZIP hợp lệ: $InputPath" }
    try {
        foreach ($entry in $archive.Entries) {
            if ($entry.FullName.EndsWith('/')) { continue }
            $relative = $entry.FullName.Replace('\', '/')
            $parts = $relative.Split('/')
            if ($relative.StartsWith('/') -or $relative -match '^[A-Za-z]:' -or
                @($parts | Where-Object { $_ -eq '.' -or $_ -eq '..' }).Count -gt 0) {
                continue
            }
            $stream = $entry.Open()
            $hash = Get-StreamHash $stream
            Add-SnapshotEntry $index $relative $entry.Length $hash
        }
    }
    finally {
        $archive.Dispose()
    }
    return ,$index
}

function Show-Paths([string] $Title, [string[]] $Paths, $BeforeIndex, $AfterIndex) {
    Write-Output "`n${Title}: $($Paths.Count)"
    foreach ($path in ($Paths | Select-Object -First $MaxPaths)) {
        if ($AfterIndex.ContainsKey($path)) {
            Write-Output "  $path ($($AfterIndex[$path].Size) byte)"
        }
        else {
            Write-Output "  $path ($($BeforeIndex[$path].Size) byte trước đó)"
        }
    }
    if ($Paths.Count -gt $MaxPaths) {
        Write-Output "  … còn $($Paths.Count - $MaxPaths) đường dẫn chưa liệt kê"
    }
}

try {
    $beforeIndex = Get-Snapshot $Before
    $afterIndex = Get-Snapshot $After

    $added = @($afterIndex.Keys | Where-Object { -not $beforeIndex.ContainsKey($_) } | Sort-Object -CaseSensitive)
    $removed = @($beforeIndex.Keys | Where-Object { -not $afterIndex.ContainsKey($_) } | Sort-Object -CaseSensitive)
    $changed = @($afterIndex.Keys | Where-Object {
        if (-not $beforeIndex.ContainsKey($_)) { return $false }
        $old = $beforeIndex[$_]
        $new = $afterIndex[$_]
        return ($old.Size -ne $new.Size -or $old.Hash -ne $new.Hash)
    } | Sort-Object -CaseSensitive)

    Write-Output "Trước trận: $($beforeIndex.Count) tệp | Sau trận: $($afterIndex.Count) tệp"
    Show-Paths 'Tệp mới' $added $beforeIndex $afterIndex
    Show-Paths 'Tệp đổi nội dung' $changed $beforeIndex $afterIndex
    Show-Paths 'Tệp không còn' $removed $beforeIndex $afterIndex
    Write-Output "`nChỉ in đường dẫn, kích thước và trạng thái; nội dung tệp không bị in ra."
}
catch {
    Write-Error "Lỗi đọc snapshot: $($_.Exception.Message)"
    exit 2
}
