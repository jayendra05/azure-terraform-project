# Reusable Azure VM Provisioning with Terraform

A configuration-driven starter project. Each server is described by one JSON file under `environments/<env>/servers/<server-folder>/vmconfig.json`. Terraform discovers all files and provisions the servers without duplicating Terraform code.

## Important scope and assumptions

- The project includes separate reusable Windows and Linux VM modules. The sample `devserver01` is Windows. For Linux, set `vm.os_type` to `linux` and provide `vm.admin_ssh_public_key` in that server's JSON.
- It creates/reuses one shared Resource Group, VNet, subnet, and NSG per environment, plus a NIC, Windows VM, OS disk, and one or more managed data disks per server.
- Linux VM support is a planned extension; add a parallel `azurerm_linux_virtual_machine` resource/module and OS-specific image/admin settings rather than mixing Windows and Linux arguments in one resource.
- Azure data disks are created and attached by Terraform. Formatting and assigning Windows drive letters happen inside the guest OS; Terraform's `drive_letter` field is only desired guest configuration. Use the sample script after validating the guest's LUN mapping.
- Review and replace `YOUR_PUBLIC_IP/32` before applying. Do not expose RDP to `0.0.0.0/0`.
- `Premium_LRS` is used in the sample for broad compatibility. Premium SSD v2 has additional region/VM/IOPS/throughput constraints; do not use it until you validate the selected VM size and region.

## 1. Install tools

Install Terraform (1.9+), Azure CLI, Git, and VS Code.

**Windows (PowerShell as Administrator):**

```powershell
winget install --id Hashicorp.Terraform -e
winget install --id Microsoft.AzureCLI -e
winget install --id Git.Git -e
winget install --id Microsoft.VisualStudioCode -e
```

Close and reopen the terminal after installation.

**Ubuntu / Debian:**

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates curl gnupg lsb-release git unzip
wget -O- https://apt.releases.hashicorp.com/gpg | sudo gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com $(. /etc/os-release && echo $VERSION_CODENAME) main" | sudo tee /etc/apt/sources.list.d/hashicorp.list
sudo apt-get update && sudo apt-get install -y terraform
curl -sL https://aka.ms/InstallAzureCLIDeb | sudo bash
```

Verify:

```bash
terraform version
az version
git --version
```

## 2. Azure login and identifiers

```bash
az login
az account list --output table
az account set --subscription "<SUBSCRIPTION_ID>"
az account show --query "{subscription:id,tenant:tenantId,name:name}" -o json
```

Create a Microsoft Entra app/service principal (run in a trusted admin terminal):

```bash
az ad app create --display-name "sp-terraform-github"
# Save the returned appId as AZURE_CLIENT_ID.
az ad sp create --id "<AZURE_CLIENT_ID>"
az ad app credential reset --id "<AZURE_CLIENT_ID>" --append
# Save password securely as AZURE_CLIENT_SECRET; it is shown only at creation.
```

Assign the service principal a role at the narrowest practical scope. For a learning subscription, Resource Group Contributor can be used after the RG exists; first-time RG creation requires Contributor at subscription scope. Remote state access also requires `Storage Blob Data Contributor` scoped to the state container/storage account. Avoid Owner unless role assignment management is genuinely required.

```bash
az role assignment create --assignee "<AZURE_CLIENT_ID>" --role "Contributor" --scope "/subscriptions/<SUBSCRIPTION_ID>"
az role assignment create --assignee "<AZURE_CLIENT_ID>" --role "Storage Blob Data Contributor" --scope "/subscriptions/<SUBSCRIPTION_ID>/resourceGroups/<STATE_RG>/providers/Microsoft.Storage/storageAccounts/<STATE_ACCOUNT>"
```

The subscription-level Contributor command is broad. In enterprise use, pre-create the target resource groups and grant Contributor only on those resource groups; grant narrowly scoped permissions for the state account separately.

## 3. Create remote state storage

Use a separate bootstrap step because Terraform cannot use a backend that it has not yet created. Example:

```bash
az group create --name rg-tfstate --location centralindia
az storage account create --name <globally-unique-storage-name> --resource-group rg-tfstate --location centralindia --sku Standard_LRS --kind StorageV2 --min-tls-version TLS1_2 --allow-blob-public-access false
az storage container create --name tfstate --account-name <globally-unique-storage-name> --auth-mode login
```

Enable storage account security features appropriate to your organization (versioning, soft delete, private endpoint/network restrictions, diagnostic logs). Grant the deployment service principal `Storage Blob Data Contributor`. With Entra authentication, the backend uses `use_azuread_auth=true`; no storage account key is required in GitHub.

Terraform state can contain secrets and resource metadata. Restrict access, enable recovery protections, and never commit state files.

## 4. Configure local credentials

In Bash:

```bash
export ARM_CLIENT_ID="<AZURE_CLIENT_ID>"
export ARM_CLIENT_SECRET="<AZURE_CLIENT_SECRET>"
export ARM_TENANT_ID="<TENANT_ID>"
export ARM_SUBSCRIPTION_ID="<SUBSCRIPTION_ID>"
export TF_VAR_subscription_id="$ARM_SUBSCRIPTION_ID"
export TF_VAR_tenant_id="$ARM_TENANT_ID"
export TF_VAR_vm_admin_password="<STRONG_WINDOWS_ADMIN_PASSWORD>"
```

In PowerShell:

```powershell
$env:ARM_CLIENT_ID = "<AZURE_CLIENT_ID>"
$env:ARM_CLIENT_SECRET = "<AZURE_CLIENT_SECRET>"
$env:ARM_TENANT_ID = "<TENANT_ID>"
$env:ARM_SUBSCRIPTION_ID = "<SUBSCRIPTION_ID>"
$env:TF_VAR_subscription_id = $env:ARM_SUBSCRIPTION_ID
$env:TF_VAR_tenant_id = $env:ARM_TENANT_ID
$env:TF_VAR_vm_admin_password = "<STRONG_WINDOWS_ADMIN_PASSWORD>"
```

Do not paste secrets into source files, command history, screenshots, or chat. Prefer a secure secret manager for local use.

## 5. Configure backend and run locally

From the repository root:

```bash
terraform init   -backend-config="resource_group_name=rg-tfstate"   -backend-config="storage_account_name=<globally-unique-storage-name>"   -backend-config="container_name=tfstate"   -backend-config="key=dev.tfstate"   -backend-config="use_azuread_auth=true"

terraform fmt -recursive
terraform validate
terraform plan -var="environment=dev" -out=dev.tfplan
terraform show dev.tfplan
terraform apply dev.tfplan
```

The backend key identifies the state file. Use a different key for each environment (`dev.tfstate`, `staging.tfstate`, `prod.tfstate`). Do not share state between environments.

If you want to validate without a configured backend, use `terraform init -backend=false`, then `terraform validate`.


## 6. Windows data-disk initialization (automatic)

For Windows servers, Terraform creates each managed disk and its attachment first. The `azurerm_virtual_machine_extension.windows_data_disk_init` resource then runs `scripts/Initialize-DataDisks.ps1` through Azure Custom Script Extension. The script and that server's `data_disks` configuration are embedded in the extension command; no public script URL or manual RDP execution is required.

The script maps the configured Azure LUN to Windows `SCSILogicalUnit`, brings an offline disk online, initializes a RAW disk as GPT, creates an NTFS volume, and assigns the configured drive letter. It is designed to be repeatable: it does not format disks that already contain partitions. If the desired drive letter is occupied by another disk, it stops with an error rather than overwriting anything.

Example `vmconfig.json`:

```json
"data_disks": {
  "datadisk1": { "size_gb": 50, "lun": 1, "storage_account_type": "Standard_LRS", "caching": "None", "drive_letter": "F" },
  "datadisk2": { "size_gb": 50, "lun": 2, "storage_account_type": "Standard_LRS", "caching": "None", "drive_letter": "G" }
}
```

After adding this extension to an already deployed VM, run `terraform plan -var="environment=dev"` and inspect the plan. Applying it adds/updates the VM extension; it does not intentionally recreate the VM or managed disks. Check the extension status in Azure Portal → VM → Extensions + applications → `<vm>-initialize-data-disks`. Windows guest formatting applies only to new RAW disks or empty disks with no partitions. Back up data before making disk-layout changes.

To inspect Windows disk-to-LUN mapping manually, run elevated PowerShell:

```powershell
Get-CimInstance Win32_DiskDrive | Format-Table Index, Model, SCSILogicalUnit, Size
Get-Disk | Format-Table Number, OperationalStatus, PartitionStyle, IsOffline, Size
```

## 7. Add another server

Create a new directory and copy/edit the JSON:

```bash
mkdir -p environments/dev/servers/devserver02
cp environments/dev/servers/devserver01/vmconfig.json environments/dev/servers/devserver02/vmconfig.json
```

Change `vm.name` and any server-specific values. Run `terraform plan` again. No module changes are required. Terraform sees the new JSON file because `fileset()` discovers `*/vmconfig.json`.

### Linux server configuration example

For a Linux server, use the same folder convention and this shape:

```json
{
  "vm": {
    "os_type": "linux",
    "name": "devlinux01",
    "computer_name": "devlinux01",
    "size": "Standard_D2s_v5",
    "admin_username": "azureuser",
    "admin_ssh_public_key": "ssh-ed25519 AAAA... replace-with-your-public-key"
  },
  "image": {
    "publisher": "Canonical",
    "offer": "0001-com-ubuntu-server-jammy",
    "sku": "22_04-lts-gen2",
    "version": "latest"
  },
  "network": { "private_ip_allocation": "Dynamic" },
  "os_disk": { "caching": "ReadWrite", "storage_type": "StandardSSD_LRS" },
  "data_disks": {}
}
```

The private SSH key remains on the administrator's workstation or approved key vault; only its public key belongs in this JSON. The shared data-disk attachment module works for either operating system. Windows guest formatting/drive letters remain an OS-level task.

## 7. Resource create vs reuse

In `environment.json`, each shared component has `mode`:
- `create`: Terraform module owns and creates the resource.
- `existing`: a Terraform data source looks up the resource and returns its ID.

For example, change `network.mode` to `existing` and provide the existing VNet name and optional resource group. Do the same for `resource_group`, `network.subnet`, and `nsg`.

A data source reads an existing object; it does not manage its lifecycle. A resource block manages an object. If a resource already exists but is not in the Terraform state, Terraform may attempt to create it and receive an `AlreadyExists` error. Import it into the correct Terraform address if Terraform should own it:

```bash
terraform import 'module.resource_group[0].azurerm_resource_group.this' '/subscriptions/<SUBSCRIPTION_ID>/resourceGroups/<RG_NAME>'
```

For an existing resource you only want to consume, prefer `mode: existing` and a data source. Do not both data-source and create the same resource.

## 10. GitHub setup

Create a GitHub repository, then:

```bash
git init
git add .
git commit -m "Initial reusable Azure Terraform framework"
git branch -M main
git remote add origin https://github.com/<ORG>/<REPO>.git
git push -u origin main
```

Create branches `dev`, `staging`, and `prod`. Protect them with pull requests, required reviews, required status checks, and no force pushes. Promote changes by merging feature -> dev -> staging -> prod.

Create GitHub Environments named `dev`, `staging`, and `prod`. Add required reviewers to staging and prod. Configure environment secrets:
- `AZURE_CLIENT_ID`
- `AZURE_CLIENT_SECRET`
- `AZURE_TENANT_ID`
- `AZURE_SUBSCRIPTION_ID`
- `VM_ADMIN_PASSWORD`
- `TFSTATE_RESOURCE_GROUP`
- `TFSTATE_STORAGE_ACCOUNT`
- `TFSTATE_CONTAINER`

For this starter, create the following **repository-level Actions secrets** so the plan jobs can access Azure:

- `AZURE_CLIENT_ID`
- `AZURE_CLIENT_SECRET`
- `AZURE_TENANT_ID`
- `AZURE_SUBSCRIPTION_ID`
- `VM_ADMIN_PASSWORD`
- `TFSTATE_RESOURCE_GROUP`
- `TFSTATE_STORAGE_ACCOUNT`
- `TFSTATE_CONTAINER`

The apply jobs also declare the `dev`, `staging`, or `prod` GitHub Environment. You can move the credentials to environment-level secrets, but then the plan job must also be granted access to the matching environment. For staging/prod, avoid putting a required-reviewer gate on the plan job; the reviewer gate should protect the apply job. A PR from an untrusted fork does not receive secrets; do not try to bypass that protection.

Configure the GitHub `dev`, `staging`, and `prod` environments under Settings -> Environments. Add required reviewers to staging/prod. The workflow's `environment: staging` or `environment: prod` pauses the apply job until approval. The dev workflow has no reviewer requirement by default, so it applies after merge; add reviewers if your policy requires them.

## 11. Workflows and exact-plan guarantee

- `feature-plan.yml`: feature branch push -> fmt, init, validate, plan; no apply.
- `pr-validation.yml`: PR -> fmt, validate, and plan; no apply.
- `deploy-dev.yml`: merge/push to dev -> plan artifact, then apply.
- `deploy-staging.yml`: staging -> plan artifact; apply job waits for GitHub Environment approval.
- `deploy-prod.yml`: prod -> plan artifact; apply job waits for GitHub Environment approval.

The plan is saved as a binary `tfplan` artifact plus a readable `tfplan.txt` review file. Review the text file/artifact before approving. The apply job downloads and applies the same binary file; it does not run a new plan after approval. Binary plans are sensitive: restrict artifact access, use short retention, and do not expose plan output containing sensitive values in public logs. A saved plan can become stale if the state changes before apply; Terraform will reject a stale plan, in which case create and review a new plan.

For a stronger enterprise setup, use GitHub OIDC instead of a long-lived client secret. The requested initial workflows use client-secret authentication. OIDC requires `permissions: id-token: write`, a federated credential on the Entra app matching the GitHub repository/environment subject, and `ARM_USE_OIDC=true`; do not mix the two auth modes.

## 10. Windows data disk drive letters

The JSON `drive_letter` is intent/documentation, not an Azure disk property. Azure attaches a disk using its LUN. Windows must then online/initialize the disk, create a partition, format NTFS, and assign a drive letter. Inspect `Get-Disk` and confirm the LUN mapping before running the sample script in `scripts/`. Never blindly format a disk that may contain data.

## 11. Troubleshooting

- `AuthorizationFailed`: check the service principal's Azure RBAC role and scope; role assignments can take several minutes to propagate.
- `InvalidSubscriptionId` / subscription errors: verify `ARM_SUBSCRIPTION_ID` and `TF_VAR_subscription_id`.
- Backend 403: grant Storage Blob Data Contributor to the principal and confirm Entra backend auth is enabled.
- `AlreadyExists`: resource exists but is not in this state. Switch to `existing` data-source mode or import it into the exact resource address.
- Address-space conflict: ensure VNet/subnet CIDRs do not overlap.
- RDP timeout: verify NSG source CIDR, routing, Windows firewall, and VM reachability. Prefer VPN/Bastion over public RDP.
- VM size/image unavailable: check region/zone quota, subscription restrictions, and image SKU availability.
- Stale plan: regenerate, inspect, and approve a new plan.
- JSON parse error: validate JSON syntax (quotes, commas, braces) and ensure the file is named exactly `vmconfig.json`.

## 12. Architecture summary

`vmconfig.json` files -> Terraform `fileset()` + `jsondecode()` -> shared environment modules/data sources -> per-server NIC and VM modules -> per-disk managed disk/attachment modules -> Azure. Remote state is stored in an Azure Blob container. GitHub Actions validates and plans feature/PR changes; environment deployment workflows save a plan artifact and apply that exact artifact after the relevant environment gate.

## 13. Provider version

The starter pins AzureRM to `~> 5.16` (allows 5.x releases from 5.16 onward, but not 6.x). Check the [AzureRM provider registry](https://registry.terraform.io/providers/hashicorp/azurerm/latest/docs) before intentionally upgrading. Commit `.terraform.lock.hcl` after the first successful `terraform init`.


## Professional GitHub Actions pipeline

The workflows in `.github/workflows/` are:

- `terraform-ci.yml`: formatting, backend-free initialization, validation and Checkov scan on feature branches and pull requests.
- `terraform-pr-plan.yml`: produces an advisory plan for PR review. It does not apply infrastructure.
- `terraform-deploy.yml`: after a merge/push to `dev`, `staging` or `prod`, creates a fresh saved plan, waits at the GitHub Environment gate, then applies that exact plan artifact.
- `terraform-destroy.yml`: manual, environment-gated destroy with a second confirmation string.

### Required GitHub Actions secrets

Configure these repository secrets (or equivalent secrets available to the plan job):

- `AZURE_CLIENT_ID`
- `AZURE_CLIENT_SECRET`
- `AZURE_TENANT_ID`
- `AZURE_SUBSCRIPTION_ID`
- `VM_ADMIN_PASSWORD`
- `TFSTATE_RESOURCE_GROUP`
- `TFSTATE_STORAGE_ACCOUNT`
- `TFSTATE_CONTAINER` (normally `tfstate`)

The service principal needs permission to provision the target resources and `Storage Blob Data Contributor` on the Terraform state storage account/container. The backend uses Azure AD data-plane authentication (`use_azuread_auth=true`).

### Configure GitHub Environments

Create environments named `dev`, `staging`, and `prod` under Settings → Environments. Configure required reviewers for `staging` and `prod`; leave `dev` without required reviewers for automatic deployment. Protect the `staging` and `prod` branches and require PR review/status checks. Do not place production credentials in unrestricted repository secrets if production requires a separate identity; adapt the workflow to use environment-scoped credentials and ensure the plan job has access without bypassing your approval policy.

### Important plan/apply behaviour

The PR plan is informational. After merge, the deployment workflow calculates a new plan against the merged commit, stores the binary plan as an artifact, and applies that same artifact after the environment gate. This avoids applying a stale PR plan. If state changes make the saved plan stale, Terraform will fail rather than silently create a new plan.

### Data disks

The Terraform root creates and attaches managed data disks using the LUN configured in each server's `vmconfig.json`. `Standard_LRS` means Standard HDD. The sample configuration includes drive-letter intent, but the current Terraform resources only create and attach the Azure disks; Windows still needs a guest-side initialization/formatting step before the volumes appear in File Explorer. Use the supplied `scripts/Initialize-DataDisks.ps1` from an elevated PowerShell session after validating LUN mapping on the selected Windows image. It skips disks that are already initialized and does not format existing volumes.

### Before first deployment

1. Create the remote state storage account and container before running Terraform.
2. Verify quota and VM SKU availability in the target Azure region.
3. Review each environment JSON; the sample NSG rules are empty by default (no inbound RDP exposure).
4. Run `terraform fmt -check -recursive`, `terraform init -backend=false`, and `terraform validate` locally.
5. Confirm the service principal roles and GitHub Environment protections.

This starter is a template, not a guarantee of successful deployment in your subscription. It has not been applied to your Azure tenant. Review all plans, quotas, network exposure, costs and provider compatibility before deployment.
