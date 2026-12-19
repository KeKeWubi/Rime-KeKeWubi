# ============================================================
#  Build the fuzzy-Z compact binary index keke_fuzzy_z_<86|98|nc>.idx
#  Pure Windows PowerShell - no Python needed.
#
#  ASCII ONLY ON PURPOSE - same rule as gen_fuzzy_idx.bat.
#  Windows PowerShell 5.1 reads a BOM-less UTF-8 file as ANSI (GBK);
#  a Chinese string literal then ends on a broken byte, swallows its
#  closing quote, and the whole script dies with a pile of
#  "unexpected token" / "missing )" ParseError. Keep this file 7-bit
#  ASCII: then it parses and prints correctly under 5.1 and 7.x, with
#  any code page, even if the BOM gets stripped on the way.
#
#  Three ways to run it:
#    1) double-click gen_fuzzy_idx.bat in the same folder   (recommended)
#    2) right-click this file - Run with PowerShell          (no args:
#       auto-locates the Rime folder, builds all three versions)
#    3) with arguments (single version):
#       powershell -NoProfile -ExecutionPolicy Bypass -File tools\gen_fuzzy_idx.ps1 "<RimeDir>" 86 "<out.idx>"
#
#  Progress is printed step by step: which dict is being read, how many
#  single-char entries it yielded, sorting, writing, elapsed time.
#  All three versions take ~30-40 s (PowerShell's Sort-Object is much
#  slower than Python's sort - that is normal, not a hang).
#
#  Algorithm is identical to tools/gen_fuzzy_idx.py:
#    single-char entries only; q = len(code)*1048576 + base-26 value;
#    sort by q ascending, stable within equal q.
#
#  Signature (full-byte coverage, no sampling blind spot):
#    h = 0
#    for each of common / system / rare, in that order:
#        h = (h * 131 + file byte length) & 0xFFFFFFFF
#        then, word by word over every 4-byte little-endian uint32
#        (the final 1-3 bytes are zero-padded on the right):
#        h = (h * 131 + word) & 0xFFFFFFFF
#    h = h ^ entry count
#    Identical to lua/keke_wubi_fuzzy_z.lua, tools/gen_fuzzy_idx.py
#    and tools/check_build.py, so all four agree bit for bit.
#
#  Format:
#    header(24B): 'KKEZ'(4B) | ver u8 | 3B pad | n u32 | sig u32 | dlen u32 | 4B pad
#    entries: n x 8B (q u32, off u32), ascending q, starting at byte 25
#    data   : per record (wlen u8, tier u8, word bytes)
# ============================================================
param(
    [string]$Rime,
    [string]$Ver,
    [string]$Out
)

$ErrorActionPreference = 'Stop'

# 32-bit mask. MUST stay [uint64]: the literal 0xFFFFFFFF would be Int32 -1
# in Windows PowerShell, and -band with -1 sign-extends to 64 bits, which
# silently disables truncation and overflows $sig to Double.
$MASK = [uint64]4294967295

$interactive = ($PSBoundParameters.Count -eq 0)

$utf8 = New-Object System.Text.UTF8Encoding($false, $false)

# Known-answer self-check: proves the 32-bit rolling hash really truncates
# on this PowerShell/.NET build before it touches any real dictionary.
function Assert-HashSanity {
    $probe = [byte[]](0x41, 0x42, 0x43)               # ABC
    $tmp   = New-Object byte[] 4
    [System.Array]::Copy($probe, 0, $tmp, 0, $probe.Length)
    $h = [uint64]0
    $h = (($h * [uint64]131) + [uint64]$probe.Length) -band $MASK
    $h = (($h * [uint64]131) + [uint64][System.BitConverter]::ToUInt32($tmp, 0)) -band $MASK
    if ($h -ne [uint64]4408266) {
        throw ("Hash self-check failed: got {0}, expected 4408266" -f $h)
    }
    $probe2 = [byte[]](0x52, 0x69, 0x6D, 0x65, 0x21)  # Rime! (tail padding)
    $h = [uint64]0
    $h = (($h * [uint64]131) + [uint64]$probe2.Length) -band $MASK
    $h = (($h * [uint64]131) + [uint64][System.BitConverter]::ToUInt32($probe2, 0)) -band $MASK
    $t = New-Object byte[] 4
    [System.Array]::Copy($probe2, 4, $t, 0, 1)
    $h = (($h * [uint64]131) + [uint64][System.BitConverter]::ToUInt32($t, 0)) -band $MASK
    if ($h -ne [uint64]3875419204) {
        throw ("Hash self-check (tail pad) failed: got {0}, expected 3875419204" -f $h)
    }
}

function Test-SingleChar([string]$s) {
    if ([string]::IsNullOrEmpty($s)) { return $false }
    if ($s.Length -eq 1) { return $true }
    if ($s.Length -eq 2 -and [char]::IsHighSurrogate($s[0]) -and [char]::IsLowSurrogate($s[1])) { return $true }
    return $false
}

function Get-Q([string]$code) {
    $n = $code.Length
    if ($n -lt 1 -or $n -gt 4) { return -1 }
    $v = [int64]0
    foreach ($ch in $code.ToCharArray()) {
        if ($ch -lt 'a' -or $ch -gt 'z') { return -1 }
        $v = $v * 26 + ([int]$ch - 97)
    }
    return [uint32]($n * 1048576 + $v)
}

function Generate-Idx {
    param([string]$RimeDir, [string]$V, [string]$OutPath)

    $RimeDir = $RimeDir.TrimEnd('\', '/')
    $sw = [System.Diagnostics.Stopwatch]::StartNew()

    $groups = @(
        @(1, "keke_wubi_dict/keke_wubi_${V}_common"),
        @(2, "keke_wubi_dict/keke_wubi_${V}_system"),
        @(3, "keke_wubi_dict/keke_wubi_${V}_rare")
    )

    $seen  = New-Object 'System.Collections.Generic.HashSet[string]'
    $recs  = New-Object 'System.Collections.Generic.List[object]'
    $sizes = @{}
    $tierCount = @{}
    $seq   = 0

    foreach ($g in $groups) {
        $tier = [byte]$g[0]
        $name = $g[1]
        $path = Join-Path $RimeDir ($name + '.dict.yaml')
        if (-not (Test-Path -LiteralPath $path)) { throw "missing dict file: $path (all three must exist, otherwise the index would be invalid)" }
        $sizes[$name] = (Get-Item -LiteralPath $path).Length

        $lines    = [System.IO.File]::ReadAllLines($path, $utf8)
        $inHeader = $true

        foreach ($line in $lines) {
            if ($inHeader) {
                if ($line.StartsWith('...')) { $inHeader = $false }
                continue
            }
            if ($line -eq '') { continue }
            if ($line.TrimStart().StartsWith('#')) { continue }
            $parts = $line.Split([char]"`t")
            if ($parts.Length -lt 2) { continue }
            $word = $parts[0].Trim()
            $code = $parts[1].Trim()
            if (-not (Test-SingleChar $word)) { continue }
            $q = Get-Q $code
            if ($q -lt 0) { continue }
            $key = "$q`t$word"
            if (-not $seen.Add($key)) { continue }
            $recs.Add(@([uint32]$q, $seq, $word, $tier))
            $seq++
            $tierCount["$tier"] = 1 + [int]$tierCount["$tier"]
        }

        Write-Host ("  - {0,-34} {1,12:N0} bytes   chars {2,8:N0}" -f (Split-Path -Leaf $path), $sizes[$name], [int]$tierCount["$tier"])
    }

    if ($recs.Count -eq 0) { throw "no records read - check that keke_wubi_${V}_*.dict.yaml exists in that folder" }

    Write-Host ("  {0:N0} records, sorting + writing ..." -f $recs.Count)

    $sorted = $recs | Sort-Object -Property @{Expression = { $_[0] } }, @{Expression = { $_[1] } }

    $msData  = New-Object System.IO.MemoryStream
    $entries = New-Object 'System.Collections.Generic.List[object]'
    $off     = [uint32]0

    foreach ($r in $sorted) {
        $word = [string]$r[2]
        $tier = [byte]$r[3]
        $wb   = $utf8.GetBytes($word)
        if ($wb.Length -gt 255) { continue }
        $rec = New-Object byte[] (2 + $wb.Length)
        $rec[0] = [byte]$wb.Length
        $rec[1] = $tier
        [Array]::Copy($wb, 0, $rec, 2, $wb.Length)
        $msData.Write($rec, 0, $rec.Length)
        $entries.Add(@([uint32]$r[0], [uint32]$off))
        $off = [uint32]($off + $rec.Length)
    }

    $n    = $entries.Count
    $dlen = [int]$msData.Length

    # Mask MUST be $MASK = [uint64]4294967295.
    # In Windows PowerShell the literal 0xFFFFFFFF is Int32 -1, and -band with
    # -1 sign-extends to 64 bits, i.e. no truncation at all: $sig then grows
    # past 2^64, silently becomes Double, and dies with
    #   Cannot convert value 7.03880119681702E+19 to type System.UInt64.
    Write-Host "  hashing three dicts byte-by-byte (full coverage, a few seconds) ..."
    $sig = [uint64]0
    foreach ($g in $groups) {
        $dp    = Join-Path $RimeDir ($g[1] + '.dict.yaml')
        $bytes = [System.IO.File]::ReadAllBytes($dp)
        $sig   = (($sig * [uint64]131) + [uint64]$bytes.Length) -band $MASK
        $full  = $bytes.Length - ($bytes.Length % 4)
        # BitConverter.ToUInt32 reads little-endian on every platform .NET runs on
        for ($i = 0; $i -lt $full; $i += 4) {
            $w   = [System.BitConverter]::ToUInt32($bytes, $i)
            $sig = (($sig * [uint64]131) + [uint64]$w) -band $MASK
        }
        if ($full -lt $bytes.Length) {
            $tmp = New-Object byte[] 4
            [System.Array]::Copy($bytes, $full, $tmp, 0, $bytes.Length - $full)
            $w   = [System.BitConverter]::ToUInt32($tmp, 0)
            $sig = (($sig * [uint64]131) + [uint64]$w) -band $MASK
        }
    }
    $sig = [uint32](($sig -bxor [uint64]$n) -band $MASK)

    $ms = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($ms)
    $bw.Write([byte[]](0x4B, 0x4B, 0x45, 0x5A))
    $bw.Write([byte]1)
    $bw.Write([byte]0); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint32]$n)
    $bw.Write([uint32]$sig)
    $bw.Write([uint32]$dlen)
    $bw.Write([byte[]](0, 0, 0, 0))
    foreach ($e in $entries) {
        $bw.Write([uint32]$e[0])
        $bw.Write([uint32]$e[1])
    }
    $dataArr = $msData.ToArray()
    $bw.Write($dataArr)
    $bw.Flush()

    [System.IO.File]::WriteAllBytes($OutPath, $ms.ToArray())
    $bw.Close(); $ms.Close(); $msData.Close()

    $sw.Stop()
    Write-Host ("  -> {0}  {1:N0} bytes  sig {2}  {3:N1}s" -f (Split-Path -Leaf $OutPath), (Get-Item -LiteralPath $OutPath).Length, $sig, $sw.Elapsed.TotalSeconds)
}

try {
    $tools = $PSScriptRoot
    if (-not $tools) { $tools = Split-Path -Parent $MyInvocation.MyCommand.Path }

    if (-not $Rime) { $Rime = Split-Path -Parent $tools }
    if (-not (Test-Path -LiteralPath $Rime)) { throw "Rime folder not found: $Rime" }

    if ($Ver) {
        if (@('86', '98', 'nc') -notcontains $Ver) { throw "Ver must be 86 / 98 / nc, got: $Ver" }
        $vers = @($Ver)
    } else {
        $vers = @('86', '98', 'nc')
    }

    Write-Host " gen_fuzzy_idx.ps1 v3 (2026-12-19, full-byte hash + uint64 mask)"
    Assert-HashSanity
    Write-Host " hash self-check: OK"

    $fullBanner = -not $Ver
    if ($fullBanner) {
        Write-Host ""
        Write-Host "============================================================"
        Write-Host " Keke Wubi - fuzzy-Z index builder"
        Write-Host (" Rime dir : {0}" -f $Rime)
        if ($Out) { Write-Host (" Output   : {0}" -f $Out) }
        else      { Write-Host (" Output   : {0}" -f (Join-Path $Rime 'lua')) }
        Write-Host (" Versions : {0}" -f ($vers -join ', '))
        Write-Host "============================================================"
        Write-Host ""
    }

    $i = 0
    foreach ($v in $vers) {
        $i++
        Write-Host ("[{0}/{1}] {2}" -f $i, $vers.Count, $v)
        $outPath = $Out
        if (-not $outPath) { $outPath = Join-Path $Rime ("lua\keke_fuzzy_z_" + $v + ".idx") }
        $luaDir = Split-Path -Parent $outPath
        if ($luaDir -and -not (Test-Path -LiteralPath $luaDir)) { New-Item -ItemType Directory -Path $luaDir -Force | Out-Null }
        Generate-Idx -RimeDir $Rime -V $v -OutPath $outPath
        Write-Host ""
    }

    if ($fullBanner) {
        Write-Host "============================================================"
        Write-Host (" Done: {0} index file(s) written" -f $vers.Count)
        Write-Host " Next: right-click the Weasel tray icon -> Redeploy"
        Write-Host "       (without redeploy the IME keeps reading the old idx)"
        Write-Host " Check: type z followed by 1-3 letters (zx, zzz)."
        Write-Host "        fuzzy-Z is on by default and hidden from the F4 menu,"
        Write-Host "        so there is nothing to turn on there."
        Write-Host "============================================================"
    }
    exit 0
}
catch {
    Write-Host ("ERROR: {0}" -f $_.Exception.Message)
    exit 1
}
finally {
    if ($interactive) {
        Write-Host ""
        Read-Host "Press Enter to close" | Out-Null
    }
}