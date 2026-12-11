param([string]$Path = "F:\ECE_385_Final_Project\Final_Project\failing_paths_100.rpt")

$lines = Get-Content $Path
$paths = @()
$cur = $null

function Get-RegBase([string]$line) {
    # line like:   Source:   raymarch_inst/sdf_scene_inst/r_d_pil_carved_reg[4]/C
    if ($line -match ':\s+(.+)$') { $p = $Matches[1].Trim() } else { $p = $line.Trim() }
    $segs = $p -split '/' | Where-Object { $_ -ne '' }
    # register is the segment before the final pin (C/D/CE/R, etc.)
    $regSeg = if ($segs.Count -ge 2) { $segs[$segs.Count-2] } else { $segs[-1] }
    # strip bit index [N]
    $regSeg = ($regSeg -replace '\[.*\]','')
    # strip trailing _reg suffix for grouping key
    $base = $regSeg -replace '_reg$',''
    return $base
}

foreach ($ln in $lines) {
    if ($ln -match 'Slack \(VIOLATED\)\s*:\s*(-?\d+\.\d+)ns') {
        if ($cur) { $paths += $cur }
        $cur = [pscustomobject]@{ Slack=[double]$Matches[1]; Src=''; Dst=''; Levels=0 }
    }
    elseif ($cur -and $ln -match '^\s*Source:\s+') {
        $cur.Src = Get-RegBase $ln
    }
    elseif ($cur -and $ln -match '^\s*Destination:\s+') {
        $cur.Dst = Get-RegBase $ln
    }
    elseif ($cur -and $ln -match 'Logic Levels:\s+(\d+)') {
        $cur.Levels = [int]$Matches[1]
    }
}
if ($cur) { $paths += $cur }

Write-Output ("TOTAL_PATHS_PARSED=" + $paths.Count)
Write-Output "=== TOP 15 WORST INDIVIDUAL PATHS ==="
$paths | Sort-Object Slack | Select-Object -First 15 | ForEach-Object {
    Write-Output ("{0,8:F3} ns  L{1,-3} {2} -> {3}" -f $_.Slack, $_.Levels, $_.Src, $_.Dst)
}

Write-Output ""
Write-Output "=== GROUPED BY src->dst (worst slack per group) ==="
$groups = $paths | Group-Object { "$($_.Src) -> $($_.Dst)" }
$groups | ForEach-Object {
    $worst = ($_.Group | Measure-Object Slack -Minimum).Minimum
    $maxLv = ($_.Group | Measure-Object Levels -Maximum).Maximum
    [pscustomobject]@{ Group=$_.Name; WorstSlack=$worst; Count=$_.Count; MaxLevels=$maxLv }
} | Sort-Object WorstSlack | Select-Object -First 12 | ForEach-Object {
    Write-Output ("{0,8:F3} ns  x{1,-3} L{2,-3} {3}" -f $_.WorstSlack, $_.Count, $_.MaxLevels, $_.Group)
}