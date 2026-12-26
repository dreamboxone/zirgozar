# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Zirgozar contributors
param(
    [Parameter(Mandatory = $true)]
    [string] $ArchiveDirectory
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

$archives = @(Get-ChildItem -LiteralPath $ArchiveDirectory -File -Filter 'packages_*.zip')
foreach ($manager in 'apk', 'ipk') {
    if (-not ($archives.Name -like "packages_${manager}_*.zip")) {
        throw "Missing $manager package ZIPs"
    }
}

$workingDirectory = Join-Path ([IO.Path]::GetTempPath()) ([IO.Path]::GetRandomFileName())
$destination = $workingDirectory.PadRight(90, 'x')
foreach ($archive in $archives) {
    try {
        Expand-Archive -LiteralPath $archive.FullName -DestinationPath $destination
        $zip = [IO.Compression.ZipFile]::OpenRead($archive.FullName)
        try {
            foreach ($entry in $zip.Entries) {
                if ($entry.Name) {
                    $path = Join-Path $destination $entry.FullName
                    if ($path.Length -ge 260) {
                        throw "Extracted path exceeds the legacy Windows limit: $path"
                    }
                    $file = Get-Item -LiteralPath $path
                    if ($file.PSIsContainer -or $file.Length -ne $entry.Length) {
                        throw "Incomplete extraction: $path"
                    }
                }
            }
        } finally {
            $zip.Dispose()
        }
        Write-Output "Extracted and checked $($archive.Name)"
    } finally {
        if (Test-Path -LiteralPath $destination) {
            Remove-Item -LiteralPath $destination -Recurse -Force
        }
    }
}
