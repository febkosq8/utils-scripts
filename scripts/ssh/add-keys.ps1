# Adds Febkosq8's public SSH keys to the current user's authorized_keys without duplicates.
# Usage: irm 'https://github.com/febkosq8/utils-scripts/releases/latest/download/add-keys.ps1' | iex
# create-user.sh and add-keys.sh write the same block. A change to its format goes in all three at once.
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'

$scriptVersion = '1.0.1'
$keysUrl = 'https://github.com/febkosq8/utils-scripts/releases/latest/download/ssh-keys.pub'
$sshDirectory = Join-Path $HOME '.ssh'
$authorizedKeysPath = Join-Path $sshDirectory 'authorized_keys'
$downloadPath = [System.IO.Path]::GetTempFileName()
$outputPath = $null
$backupPath = $null

# Returns the key in a line, its comment and if options stand in front of it, such as from=. Returns nothing for another line.
function Read-KeyLine([string]$Line) {
    if ($Line -cmatch '^\s*(?<options>(?:"(?:\\"|[^"])*"|[^\s"#])(?:"(?:\\"|[^"])*"|[^\s"])*\s+)??(?<type>(?:ssh-|ecdsa-|sk-)\S+)\s+(?<data>\S+)\s*(?<comment>.*?)\s*$') {
        [pscustomobject]@{
            Key = "$($Matches['type']) $($Matches['data'])"
            Comment = [string]$Matches['comment']
            HasOptions = [bool]$Matches['options']
            Options = ([string]$Matches['options']).Trim()
        }
    }
}

# Returns for each key the number of its first line, and the options of all its lines, in order and each once.
function Get-KeyOptions($Lines) {
    $found = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
    $seen = New-TextSet
    $lineNumber = 0
    foreach ($line in $Lines) {
        $lineNumber++
        $parsed = Read-KeyLine $line
        if (-not $parsed -or -not $seen.Add("$($parsed.Key)`n$($parsed.Options)")) { continue }
        if (-not $found.ContainsKey($parsed.Key)) { $found[$parsed.Key] = [pscustomobject]@{ LineNumber = $lineNumber; Options = '' } }
        $found[$parsed.Key].Options += "$($parsed.Options)`n"
    }
    return $found
}

# Your own line keeps a key first, then Febkosq8, a web address, GitHub and another user.
function Get-SourceRank([string]$Source) {
    if ($Source -ceq $keysUrl) { return 1 }
    if ($Source -cmatch '^User ') { return 4 }
    if ($Source -cmatch '^https://github\.com/[^/]+\.keys$') { return 3 }
    return 2
}

function New-TextSet {
    return , [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
}

try {
    # The new file would take the place of the link, and the file that it leads to would not get the keys. So the user decides.
    # Get-Item also finds a link that leads nowhere, and Test-Path does not.
    $keysItem = Get-Item -LiteralPath $authorizedKeysPath -Force -ErrorAction SilentlyContinue
    if ($keysItem -and $keysItem.LinkType -in 'SymbolicLink', 'Junction') {
        throw "'$authorizedKeysPath' is a link to '$($keysItem.Target)'. Nothing is changed. Replace the link with a normal file, and run this again."
    }

    Write-Host 'Downloading Febkosq8 public SSH keys.'
    Invoke-WebRequest -UseBasicParsing -Uri $keysUrl -OutFile $downloadPath

    $keysToAdd = [System.Collections.Generic.List[object]]::new()
    $wantedKeys = New-TextSet
    foreach ($line in [System.IO.File]::ReadAllLines($downloadPath)) {
        $parsed = Read-KeyLine $line
        if ($parsed -and -not $parsed.HasOptions -and $wantedKeys.Add($parsed.Key)) {
            $keysToAdd.Add($parsed)
        }
    }
    if ($keysToAdd.Count -eq 0) {
        throw 'The downloaded public-key file is empty or contains no valid keys.'
    }

    # A key of this repository on a line of your own moves into the block. Your other lines stay, above and below it. $rows has the keys that these scripts added, each with its source.
    $aboveLines = [System.Collections.Generic.List[string]]::new()
    $belowLines = [System.Collections.Generic.List[string]]::new()
    $rows = [System.Collections.Generic.List[object]]::new()
    $ownKeys = New-TextSet
    $limitedKeys = New-TextSet
    $keysThere = New-TextSet
    $keptLines = New-TextSet
    $isPlaced = $false
    $inside = ''
    $source = ''

    $oldLines = @()
    if (Test-Path -LiteralPath $authorizedKeysPath) {
        $oldLines = [System.IO.File]::ReadAllLines($authorizedKeysPath)
    }
    foreach ($line in $oldLines) {
        # The other marks are those of older versions.
        $start = ''
        $end = ''
        if ($line -ceq '# fus: SSH keys - start') { $start = 'fus' }
        elseif ($line -ceq '# fus: SSH keys - end') { $end = 'fus' }
        elseif ($line -cmatch '^# <-- BEGIN [0-9]+ keys from .* -->$') { $start = 'add-keys' }
        elseif ($line -cmatch '^# <-- END keys from ') { $end = 'add-keys' }
        elseif ($line -cmatch '^# <--Febkosq8 (.*) keys - start-->$') { $start = $Matches[1] }
        elseif ($line -cmatch '^# <--Febkosq8 (.*) keys - end-->$') { $end = $Matches[1] }

        if (($start -and $inside) -or ($end -and $end -cne $inside)) {
            throw "The start and end lines of a block of SSH keys in '$authorizedKeysPath' do not match up. Fix them by hand first."
        }
        if ($start) {
            $inside = $start
            $isPlaced = $true
            $source = if ($start -ceq 'add-keys') { $keysUrl } else { '' }
            continue
        }
        if ($end) {
            $inside = ''
            continue
        }

        $parsed = Read-KeyLine $line
        $text = $line
        if ($inside) {
            if ($inside -ceq 'fus' -and $line.StartsWith('# Source: ', [System.StringComparison]::Ordinal)) {
                $source = $line.Substring(10)
                continue
            }
            if (-not $parsed) { continue }
            if ($inside -cne 'fus' -and $inside -cne 'add-keys') {
                # In these blocks of older versions, the comment of a key is its source.
                $source = $parsed.Comment -creplace '^github\.com/(.*)$', 'https://github.com/$1.keys'
                if ($source -cnotmatch '^https://\S+$') { $source = '' }
                elseif (-not $parsed.HasOptions) { $text = $parsed.Key }
            }
        }

        # A key in a block without a source was put in by hand, so it counts as your own.
        if ($inside -and $source) {
            $rows.Add([pscustomobject]@{ Source = $source; Text = $text; Key = $parsed.Key; HasOptions = $parsed.HasOptions })
            if ($parsed.HasOptions) { [void]$limitedKeys.Add($parsed.Key) } else { [void]$keysThere.Add($parsed.Key) }
            continue
        }
        if ($parsed -and $parsed.HasOptions) {
            [void]$limitedKeys.Add($parsed.Key)
            [void]$keptLines.Add($line)
        }
        elseif ($parsed) {
            [void]$ownKeys.Add($parsed.Key)
        }
        if ($isPlaced) { $belowLines.Add($line) } else { $aboveLines.Add($line) }
    }
    if ($inside) {
        throw "The start and end lines of a block of SSH keys in '$authorizedKeysPath' do not match up. Fix them by hand first."
    }

    $blockLines = [System.Collections.Generic.List[string]]::new()
    $keptKeys = New-TextSet
    $adoptedKeys = New-TextSet
    $added = 0
    $keyNumber = 0
    foreach ($key in $keysToAdd) {
        $keyNumber++
        Write-Host "Key #${keyNumber}: $($key.Key)"
        $isOwn = $ownKeys.Contains($key.Key)
        $isLimited = $limitedKeys.Contains($key.Key)
        $isThere = $keysThere.Contains($key.Key)
        if ($isOwn -and -not $isLimited) {
            [void]$adoptedKeys.Add($key.Key)
            [void]$ownKeys.Remove($key.Key)
            $isOwn = $false
            Write-Host "Status #${keyNumber}: moved from your own line into the block"
        }
        elseif ($isOwn -or $isLimited -or $isThere) {
            Write-Host "Status #${keyNumber}: already present"
        }
        else {
            $added++
            Write-Host "Status #${keyNumber}: added"
        }
        # A line without options next to one with them, such as from=, would lift the limit. One that was there already stays.
        if ($isOwn -or ($isLimited -and -not $isThere)) { continue }
        $blockLines.Add("# Source: $keysUrl")
        $blockLines.Add("$($key.Key) $($key.Comment)".TrimEnd())
        [void]$keptKeys.Add($key.Key)
    }
    foreach ($rank in 1..4) {
        foreach ($row in $rows) {
            if ((Get-SourceRank $row.Source) -ne $rank) { continue }
            if ($row.HasOptions) {
                if (-not $keptLines.Add($row.Text)) { continue }
            }
            elseif ($ownKeys.Contains($row.Key) -or -not $keptKeys.Add($row.Key)) { continue }
            $blockLines.Add("# Source: $($row.Source)")
            $blockLines.Add($row.Text)
        }
    }

    # Your own lines, without those of the keys that move into the block.
    $isAdoptedLine = [System.Predicate[string]] {
        param($line)
        $parsed = Read-KeyLine $line
        [bool]($parsed -and -not $parsed.HasOptions -and $adoptedKeys.Contains($parsed.Key))
    }
    [void]$aboveLines.RemoveAll($isAdoptedLine)
    [void]$belowLines.RemoveAll($isAdoptedLine)

    $finalLines = [System.Collections.Generic.List[string]]::new()
    $finalLines.AddRange($aboveLines)
    if ($blockLines.Count -gt 0) {
        $finalLines.Add('# fus: SSH keys - start')
        $finalLines.Add("# Managed by fus: https://github.com/febkosq8/utils-scripts @ v$scriptVersion")
        $finalLines.Add('# Manual changes between the start and end line will be lost at the next sync run.')
        # The month in English, whatever the language of the system.
        $now = [System.DateTime]::UtcNow.ToString('dd-MMM-yyyy HH:mm:ss', [System.Globalization.CultureInfo]::InvariantCulture)
        $finalLines.Add("# Last sync: $now UTC")
        $finalLines.AddRange($blockLines)
        $finalLines.Add('# fus: SSH keys - end')
    }
    $finalLines.AddRange($belowLines)

    # SSH uses the first line of a key that fits, such as its from=. So the options of its lines must stay in the same order, and a new line
    # comes after them.
    $before = Get-KeyOptions $oldLines
    $after = Get-KeyOptions $finalLines
    foreach ($key in $before.Keys) {
        if (-not $after[$key].Options.StartsWith($before[$key].Options, [System.StringComparison]::Ordinal)) {
            throw "This run would change the options that count for the SSH key in line '$($before[$key].LineNumber)' of '$authorizedKeysPath', such as command= or from=. SSH uses the first line of a key that fits, so nothing was changed. Keep only one line with this key, by hand, and run it again."
        }
    }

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

    Write-Host "Finished: added $added key(s); moved $($adoptedKeys.Count) into the block; $($keysToAdd.Count - $added - $adoptedKeys.Count) already present."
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
