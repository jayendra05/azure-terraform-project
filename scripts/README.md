# Windows data disk initialization

Terraform creates and attaches managed disks, but it does **not** format them or assign Windows drive letters.

1. Copy the server's `vmconfig.json` to the VM or create a small JSON file with the same `data_disks` object.
2. Open PowerShell as Administrator.
3. Run `Get-Disk` and inspect `Number`, `Location`, `PartitionStyle`, and `UniqueId`.
4. Confirm the LUN-to-disk mapping. The sample script deliberately skips disks when it cannot identify a LUN safely.
5. Run `Set-ExecutionPolicy -Scope Process RemoteSigned` and `./Initialize-DataDisks.ps1 -ConfigPath C:\Temp\vmconfig.json`.

For enterprise automation, replace this manual step with a tested Azure VM extension/Configuration Management process for your chosen Windows image. Validate LUN mapping on that image before enabling unattended formatting.
