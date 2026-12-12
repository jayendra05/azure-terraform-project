# Run inside the Windows VM from an elevated PowerShell session.
# The JSON data_disks entries define LUN and desired drive_letter.
param(
  [Parameter(Mandatory=$true)][string]$ConfigPath
)
$config = Get-Content -Raw -Path $ConfigPath | ConvertFrom-Json

# Win32_DiskDrive.SCSITargetId reports the SCSI target/LUN for Azure data disks.
# Confirm this mapping on your selected Azure image before using unattended.
$physicalDisks = Get-CimInstance Win32_DiskDrive
$allDisks = Get-Disk

foreach ($entry in $config.data_disks.PSObject.Properties) {
  $diskConfig = $entry.Value
  $lun = [int]$diskConfig.lun
  $letter = [string]$diskConfig.drive_letter
  $physical = $physicalDisks | Where-Object { [int]$_.SCSITargetId -eq $lun } | Select-Object -First 1

  if (-not $physical) {
    Write-Warning "Could not map LUN $lun to a Windows disk. No changes made for this disk."
    continue
  }

  $disk = $allDisks | Where-Object { $_.Number -eq [int]$physical.Index } | Select-Object -First 1
  if (-not $disk) {
    Write-Warning "Windows disk index $($physical.Index) for LUN $lun was not found."
    continue
  }

  if ($disk.IsOffline) { Set-Disk -Number $disk.Number -IsOffline $false }
  if ($disk.IsReadOnly) { Set-Disk -Number $disk.Number -IsReadOnly $false }

  if ($disk.PartitionStyle -eq "RAW") {
    Initialize-Disk -Number $disk.Number -PartitionStyle GPT -PassThru |
      New-Partition -UseMaximumSize -DriveLetter $letter |
      Format-Volume -FileSystem NTFS -NewFileSystemLabel $entry.Name -Confirm:$false
  } else {
    Write-Host "Disk number $($disk.Number) for LUN $lun is already initialized; skipping."
  }
}
