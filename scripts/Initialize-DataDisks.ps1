# Idempotent Windows data-disk initialization for Azure managed disks.
# The Azure VM extension runs this script as LocalSystem.
param(
    [Parameter(Mandatory = $true)]
    [string]$ConfigPath
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $ConfigPath)) {
    throw "Disk configuration file not found: $ConfigPath"
}

$config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
if (-not $config.data_disks) {
    Write-Output 'No data_disks entries found. Nothing to do.'
    exit 0
}

# Azure may take a short time to expose newly attached disks to Windows.
$physicalDisks = @()
for ($attempt = 1; $attempt -le 12; $attempt++) {
    Update-HostStorageCache -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 5
    $physicalDisks = @(Get-CimInstance -ClassName Win32_DiskDrive)
    if ($physicalDisks.Count -gt 1) { break }
}

foreach ($entry in $config.data_disks.PSObject.Properties) {
    $diskName = [string]$entry.Name
    $diskConfig = $entry.Value
    $lun = [int]$diskConfig.lun
    $letter = ([string]$diskConfig.drive_letter).Trim().TrimEnd(':').ToUpperInvariant()

    if ($letter -notmatch '^[D-Z]$') {
        throw "Invalid drive letter '$letter' for disk '$diskName'. Use a letter D-Z."
    }

    # On Azure SCSI-attached data disks, the Windows logical unit is the Azure LUN.
    $matches = @($physicalDisks | Where-Object { [int]$_.SCSILogicalUnit -eq $lun })
    if ($matches.Count -ne 1) {
        throw "Expected exactly one Windows disk for Azure LUN $lun; found $($matches.Count). No disk was changed for '$diskName'."
    }

    $diskNumber = [int]$matches[0].Index
    $disk = Get-Disk -Number $diskNumber

    if (Get-Volume -DriveLetter $letter -ErrorAction SilentlyContinue) {
        $existingLetterDisk = Get-Partition -DriveLetter $letter -ErrorAction SilentlyContinue | Get-Disk
        if (-not $existingLetterDisk -or $existingLetterDisk.Number -ne $diskNumber) {
            throw "Drive letter ${letter}: is already used by another disk. Refusing to overwrite it."
        }
    }

    if ($disk.IsOffline) { Set-Disk -Number $diskNumber -IsOffline $false }
    if ($disk.IsReadOnly) { Set-Disk -Number $diskNumber -IsReadOnly $false }
    $disk = Get-Disk -Number $diskNumber

    if ($disk.PartitionStyle -eq 'RAW') {
        Initialize-Disk -Number $diskNumber -PartitionStyle GPT | Out-Null
        $partition = New-Partition -DiskNumber $diskNumber -UseMaximumSize -DriveLetter $letter
        Format-Volume -Partition $partition -FileSystem NTFS -NewFileSystemLabel $diskName -Confirm:$false -Force | Out-Null
        Write-Output "Initialized LUN $lun as ${letter}: (NTFS)."
        continue
    }

    # Never format a disk that already has partitions or a filesystem.
    $partitions = @(Get-Partition -DiskNumber $diskNumber -ErrorAction SilentlyContinue)
    if ($partitions.Count -eq 0) {
        $partition = New-Partition -DiskNumber $diskNumber -UseMaximumSize -DriveLetter $letter
        Format-Volume -Partition $partition -FileSystem NTFS -NewFileSystemLabel $diskName -Confirm:$false -Force | Out-Null
        Write-Output "Created and formatted an empty partition on LUN $lun as ${letter}:."
    } else {
        $target = $partitions | Where-Object { $_.Type -notin @('Reserved', 'System') } | Select-Object -First 1
        if ($target -and -not $target.DriveLetter) {
            Set-Partition -DiskNumber $diskNumber -PartitionNumber $target.PartitionNumber -NewDriveLetter $letter
            Write-Output "Assigned ${letter}: to the existing partition on LUN $lun; no formatting performed."
        } elseif ($target -and $target.DriveLetter -eq [char]$letter) {
            Write-Output "LUN $lun is already configured as ${letter}:; no changes needed."
        } else {
            Write-Warning "LUN $lun already has partitions. No formatting or drive-letter changes were made. Inspect Disk Management."
        }
    }
}

Write-Output 'Azure data-disk initialization completed.'
