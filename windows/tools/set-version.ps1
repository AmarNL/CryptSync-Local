# Fills in the version files that the build needs, from version.txt.
# Does the same job as GitWCRev and NAnt, which GitHub's build machines don't have.
$ErrorActionPreference = 'Stop'
$windows = Split-Path $PSScriptRoot
$root = Split-Path $windows
$major, $minor, $micro, $rev = (Get-Content "$root/version.txt" -Raw).Trim().Split('.')
$date = git -C $root log -1 --format=%cd --date=format:'%Y/%m/%d %H:%M:%S'

function Expand-Template($from, $to) {
    $text = Get-Content "$windows/$from" -Raw
    $text = $text.Replace('$MajorVersion$', $major).Replace('$MinorVersion$', $minor)
    $text = $text.Replace('$MicroVersion$', $micro).Replace('$WCREV$', $rev).Replace('$WCDATE$', $date)
    Set-Content "$windows/$to" $text -NoNewline -Encoding ascii
}

Expand-Template 'src/version.in' 'src/version.h'
Expand-Template 'src/Setup/VersionNumberInclude.in.wxi' 'src/Setup/VersionNumberInclude.wxi'
Write-Host "CryptSync $major.$minor.$micro.$rev"
