
param(
    [Parameter(Mandatory = $true)]
    [string]$ConfigPath
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path -LiteralPath $ConfigPath)) {
    throw "Configuration file not found: $ConfigPath"
}

$config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json

if (-not $config.data_disks) {
    throw "No data_disks section found in the JSON configuration."
}

# Refresh Windows disk information.
Update-HostStorageCache
Start-Sleep -Seconds 5

$physicalDisks = Get-CimInstance Win32_DiskDrive
$windowsDisks = Get-Disk

foreach ($entry in $config.data_disks.PSObject.Properties) {

    $diskName = $entry.Name
    $diskConfig = $entry.Value

    $lun = [int]$diskConfig.lun
    $driveLetter = ([string]$diskConfig.drive_letter).Trim().TrimEnd(':').ToUpper()

    Write-Host "`nProcessing $diskName (LUN $lun, drive ${driveLetter}:)" -ForegroundColor Cyan

    # Azure data disk LUN maps to SCSILogicalUnit.
    $physical = @(
        $physicalDisks | Where-Object {
            $_.SCSILogicalUnit -eq $lun
        }
    )

    if ($physical.Count -ne 1) {
        Write-Warning "Expected one disk for LUN $lun but found $($physical.Count). Skipping."
        continue
    }

    $diskNumber = [int]$physical[0].Index
    $disk = Get-Disk -Number $diskNumber -ErrorAction SilentlyContinue

    if (-not $disk) {
        Write-Warning "Windows disk number $diskNumber was not found. Skipping."
        continue
    }

    # Never initialize or format an existing partitioned disk.
    if ($disk.PartitionStyle -ne "RAW") {
        Write-Warning "Disk $diskNumber is already initialized ($($disk.PartitionStyle)). No formatting performed."
        continue
    }

    if (Get-Volume -DriveLetter $driveLetter -ErrorAction SilentlyContinue) {
        Write-Warning "Drive letter ${driveLetter}: is already in use. Skipping."
        continue
    }

    if ($disk.IsOffline) {
        Set-Disk -Number $diskNumber -IsOffline $false
    }

    if ($disk.IsReadOnly) {
        Set-Disk -Number $diskNumber -IsReadOnly $false
    }

    Initialize-Disk -Number $diskNumber -PartitionStyle GPT

    $partition = New-Partition `
        -DiskNumber $diskNumber `
        -UseMaximumSize `
        -DriveLetter $driveLetter

    Format-Volume `
        -Partition $partition `
        -FileSystem NTFS `
        -NewFileSystemLabel $diskName `
        -Confirm:$false

    Write-Host "Successfully initialized $diskName as ${driveLetter}:" -ForegroundColor Green
}

Write-Host "`nDisk initialization script completed." -ForegroundColor Green
