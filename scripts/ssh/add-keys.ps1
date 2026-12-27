# Adds Febkosq8's public SSH keys to the current user's authorized_keys without duplicates.
# Usage: irm 'https://github.com/febkosq8/utils-scripts/releases/latest/download/add-keys.ps1' | iex
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$keysUrl = 'https://github.com/febkosq8/utils-scripts/releases/latest/download/ssh-keys.pub'
# The start and end lines of the block have this address in them. It must stay as it is, or a rerun does not find an older block.
$markerUrl = 'https://raw.githubusercontent.com/febkosq8/utils-scripts/main/scripts/ssh/ssh-keys.pub'
$sshDirectory = Join-Path $HOME '.ssh'
$authorizedKeysPath = Join-Path $sshDirectory 'authorized_keys'
$downloadPath = [System.IO.Path]::GetTempFileName()
$outputPath = $null
$backupPath = $null

try {
    Write-Host 'Downloading Febkosq8 public SSH keys.'
    Invoke-WebRequest -UseBasicParsing -Uri $keysUrl -OutFile $downloadPath

    $downloadedKeys = [System.IO.File]::ReadAllLines($downloadPath)
    $keysToAdd = [System.Collections.Generic.List[object]]::new()
    $wantedIdentities = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)

    foreach ($keyLine in $downloadedKeys) {
        $fields = $keyLine -split '\s+'
        if ($fields.Count -ge 2) {
            $identity = "$($fields[0]) $($fields[1])"
            if ($wantedIdentities.Add($identity)) {
                $keysToAdd.Add([pscustomobject]@{
                    Identity = $identity
                    Line = $keyLine.Trim()
                })
            }
        }
    }

    if ($keysToAdd.Count -eq 0) {
        throw 'The downloaded public-key file is empty or contains no valid keys.'
    }

    $beginMarkerPrefix = '# <-- BEGIN '
    $beginMarkerSuffix = " keys from $markerUrl -->"
    $beginMarker = "$beginMarkerPrefix$($keysToAdd.Count)$beginMarkerSuffix"
    $endMarkerPrefix = "# <-- END keys from $markerUrl | Last sync: "

    $remainingLines = [System.Collections.Generic.List[string]]::new()
    $managedLines = [System.Collections.Generic.List[string]]::new()
    $managedIdentities = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)

    $afterLines = [System.Collections.Generic.List[string]]::new()
    $isPlaced = $false

    if (Test-Path -LiteralPath $authorizedKeysPath) {
        foreach ($line in [System.IO.File]::ReadAllLines($authorizedKeysPath)) {
            if (
                $line.StartsWith($beginMarkerPrefix, [System.StringComparison]::Ordinal) -and
                $line.EndsWith($beginMarkerSuffix, [System.StringComparison]::Ordinal)
            ) {
                # The block stays where it is: lines below its start line go after it.
                $isPlaced = $true
                continue
            }
            if ($line.StartsWith($endMarkerPrefix, [System.StringComparison]::Ordinal)) {
                continue
            }

            $fields = $line -split '\s+'
            $isManaged = $false
            for ($index = 0; $index -lt ($fields.Count - 1); $index++) {
                $identity = "$($fields[$index]) $($fields[$index + 1])"
                if ($wantedIdentities.Contains($identity)) {
                    if ($managedIdentities.Add($identity)) {
                        $managedLines.Add($line)
                    }
                    $isManaged = $true
                    break
                }
            }

            if (-not $isManaged) {
                if ($isPlaced) {
                    $afterLines.Add($line)
                }
                else {
                    $remainingLines.Add($line)
                }
            }
        }
    }

    $added = 0
    $alreadyPresent = 0
    $keyNumber = 0
    foreach ($key in $keysToAdd) {
        $keyNumber++
        Write-Host "Key #${keyNumber}: $($key.Identity)"
        if ($managedIdentities.Add($key.Identity)) {
            $managedLines.Add($key.Line)
            $added++
            Write-Host "Status #${keyNumber}: added"
        }
        else {
            $alreadyPresent++
            Write-Host "Status #${keyNumber}: already present"
        }
    }

    $finalLines = [System.Collections.Generic.List[string]]::new()
    if ($remainingLines.Count -gt 0) {
        $finalLines.AddRange($remainingLines)
        if (-not $isPlaced -and $remainingLines[$remainingLines.Count - 1] -ne '') {
            $finalLines.Add('')
        }
    }

    $finalLines.Add($beginMarker)
    $finalLines.AddRange($managedLines)
    $lastSync = [System.DateTime]::UtcNow.ToString("dd-MMM-yyyy HH:mm:ss 'UTC'", [System.Globalization.CultureInfo]::InvariantCulture)
    $finalLines.Add("$endMarkerPrefix$lastSync -->")
    $finalLines.AddRange($afterLines)

    New-Item -ItemType Directory -Path $sshDirectory -Force | Out-Null
    $outputPath = Join-Path $sshDirectory ".authorized_keys.$([System.Guid]::NewGuid().ToString('N')).tmp"
    $utf8WithoutBom = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllLines($outputPath, $finalLines, $utf8WithoutBom)

    if (Test-Path -LiteralPath $authorizedKeysPath) {
        $backupPath = Join-Path $sshDirectory ".authorized_keys.$([System.Guid]::NewGuid().ToString('N')).bak"
        [System.IO.File]::Replace($outputPath, $authorizedKeysPath, $backupPath)
        $outputPath = $null
        Remove-Item -LiteralPath $backupPath
        $backupPath = $null
    }
    else {
        [System.IO.File]::Move($outputPath, $authorizedKeysPath)
        $outputPath = $null
    }

    Write-Host "Finished: added $added key(s); $alreadyPresent already present."
}
finally {
    if (Test-Path -LiteralPath $downloadPath) {
        Remove-Item -LiteralPath $downloadPath
    }
    if ($null -ne $outputPath -and (Test-Path -LiteralPath $outputPath)) {
        Remove-Item -LiteralPath $outputPath
    }
    if ($null -ne $backupPath -and (Test-Path -LiteralPath $backupPath)) {
        Remove-Item -LiteralPath $backupPath
    }
}
