# Shared environment infrastructure. Create or reuse is selected in environment.json.
module "resource_group" {
  count    = local.environment_config.resource_group.mode == "create" ? 1 : 0
  source   = "./modules/resource-group"
  name     = local.environment_config.resource_group.name
  location = local.environment_config.location
  tags     = local.environment_config.tags
}

data "azurerm_resource_group" "existing" {
  count = local.environment_config.resource_group.mode == "existing" ? 1 : 0
  name  = local.environment_config.resource_group.name
}

locals {
  resource_group_name = local.environment_config.resource_group.mode == "create" ? module.resource_group[0].name : data.azurerm_resource_group.existing[0].name
  resource_group_id   = local.environment_config.resource_group.mode == "create" ? module.resource_group[0].id : data.azurerm_resource_group.existing[0].id
}

module "virtual_network" {
  count               = local.environment_config.network.mode == "create" ? 1 : 0
  source              = "./modules/virtual-network"
  name                = local.environment_config.network.vnet_name
  resource_group_name = local.resource_group_name
  location            = local.environment_config.location
  address_space       = local.environment_config.network.address_space
  tags                = local.environment_config.tags
}

data "azurerm_virtual_network" "existing" {
  count               = local.environment_config.network.mode == "existing" ? 1 : 0
  name                = local.environment_config.network.vnet_name
  resource_group_name = local.environment_config.network.vnet_resource_group_name != "" ? local.environment_config.network.vnet_resource_group_name : local.resource_group_name
}

locals {
  vnet_name = local.environment_config.network.vnet_name
  vnet_rg   = local.environment_config.network.vnet_resource_group_name != "" ? local.environment_config.network.vnet_resource_group_name : local.resource_group_name
  vnet_id   = local.environment_config.network.mode == "create" ? module.virtual_network[0].id : data.azurerm_virtual_network.existing[0].id
}

module "subnet" {
  count                = local.environment_config.network.subnet.mode == "create" ? 1 : 0
  source               = "./modules/subnet"
  name                 = local.environment_config.network.subnet.name
  resource_group_name  = local.vnet_rg
  virtual_network_name = local.vnet_name
  address_prefixes     = local.environment_config.network.subnet.address_prefixes

  # The subnet resource uses the VNet name (a string), so Terraform cannot
  # infer that the VNet module must finish first.
  depends_on = [module.virtual_network]
}

data "azurerm_subnet" "existing" {
  count                = local.environment_config.network.subnet.mode == "existing" ? 1 : 0
  name                 = local.environment_config.network.subnet.name
  virtual_network_name = local.vnet_name
  resource_group_name  = local.vnet_rg
}

locals {
  subnet_id = local.environment_config.network.subnet.mode == "create" ? module.subnet[0].id : data.azurerm_subnet.existing[0].id
}

module "network_security_group" {
  count               = local.environment_config.nsg.mode == "create" ? 1 : 0
  source              = "./modules/network-security-group"
  name                = local.environment_config.nsg.name
  resource_group_name = local.resource_group_name
  location            = local.environment_config.location
  rules               = local.environment_config.nsg.rules
  tags                = local.environment_config.tags
}

data "azurerm_network_security_group" "existing" {
  count               = local.environment_config.nsg.mode == "existing" ? 1 : 0
  name                = local.environment_config.nsg.name
  resource_group_name = local.environment_config.nsg.resource_group_name != "" ? local.environment_config.nsg.resource_group_name : local.resource_group_name
}

locals {
  nsg_id = local.environment_config.nsg.mode == "create" ? module.network_security_group[0].id : data.azurerm_network_security_group.existing[0].id
}

module "network_interface" {
  for_each              = local.servers
  source                = "./modules/network-interface"
  name                  = "${each.value.vm.name}-nic"
  resource_group_name   = local.resource_group_name
  location              = local.environment_config.location
  subnet_id             = local.subnet_id
  nsg_id                = local.nsg_id
  private_ip_allocation = try(each.value.network.private_ip_allocation, "Dynamic")
  private_ip_address    = try(each.value.network.private_ip_address, null)
  tags                  = local.environment_config.tags
}

module "virtual_machine" {
  for_each = {
    for name, server in local.servers : name => server
    if try(server.vm.os_type, "windows") == "windows"
  }
  source               = "./modules/virtual-machine"
  vm_name              = each.value.vm.name
  vm_size              = each.value.vm.size
  resource_group_name  = local.resource_group_name
  location             = local.environment_config.location
  network_interface_id = module.network_interface[each.key].id
  admin_username       = each.value.vm.admin_username
  admin_password       = var.vm_admin_password
  computer_name        = try(each.value.vm.computer_name, each.value.vm.name)
  image_publisher      = each.value.image.publisher
  image_offer          = each.value.image.offer
  image_sku            = each.value.image.sku
  image_version        = try(each.value.image.version, "latest")
  os_disk_name         = "${each.value.vm.name}-osdisk"
  os_disk_caching      = try(each.value.os_disk.caching, "ReadWrite")
  os_disk_storage_type = try(each.value.os_disk.storage_type, "StandardSSD_LRS")
  tags                 = local.environment_config.tags
}

module "linux_virtual_machine" {
  for_each = {
    for name, server in local.servers : name => server
    if try(server.vm.os_type, "windows") == "linux"
  }
  source               = "./modules/linux-virtual-machine"
  vm_name              = each.value.vm.name
  computer_name        = try(each.value.vm.computer_name, each.value.vm.name)
  vm_size              = each.value.vm.size
  resource_group_name  = local.resource_group_name
  location             = local.environment_config.location
  network_interface_id = module.network_interface[each.key].id
  admin_username       = each.value.vm.admin_username
  admin_ssh_public_key = each.value.vm.admin_ssh_public_key
  image_publisher      = each.value.image.publisher
  image_offer          = each.value.image.offer
  image_sku            = each.value.image.sku
  image_version        = try(each.value.image.version, "latest")
  os_disk_name         = "${each.value.vm.name}-osdisk"
  os_disk_caching      = try(each.value.os_disk.caching, "ReadWrite")
  os_disk_storage_type = try(each.value.os_disk.storage_type, "StandardSSD_LRS")
  tags                 = local.environment_config.tags
}

locals {
  server_vm_ids = merge(
    { for name, vm in module.virtual_machine : name => vm.id },
    { for name, vm in module.linux_virtual_machine : name => vm.id }
  )
}

module "managed_disk" {
  for_each             = local.data_disks
  source               = "./modules/managed-disk"
  name                 = "${each.value.server_name}-${each.value.disk_name}"
  resource_group_name  = local.resource_group_name
  location             = local.environment_config.location
  storage_account_type = each.value.config.storage_account_type
  disk_size_gb         = each.value.config.size_gb
  create_option        = "Empty"
  vm_id                = local.server_vm_ids[each.value.server_name]
  lun                  = each.value.config.lun
  caching              = try(each.value.config.caching, "None")
  tags                 = local.environment_config.tags
}

# Automatically initialize Windows data disks after all managed-disk attachments
# have completed. The script and per-VM disk map are embedded in the extension
# command, so no public script hosting or manual RDP step is required.
locals {
  windows_servers_with_data_disks = {
    for server_name, server in local.servers : server_name => server
    if try(server.vm.os_type, "windows") == "windows" && length(try(server.data_disks, {})) > 0
  }
}

resource "azurerm_virtual_machine_extension" "windows_data_disk_init" {
  for_each = local.windows_servers_with_data_disks

  name                       = "${each.value.vm.name}-initialize-data-disks"
  virtual_machine_id         = module.virtual_machine[each.key].id
  publisher                  = "Microsoft.Compute"
  type                       = "CustomScriptExtension"
  type_handler_version       = "1.10"
  auto_upgrade_minor_version = true
  force_update_tag           = md5("${file("${path.module}/scripts/Initialize-DataDisks.ps1")}-${jsonencode(each.value.data_disks)}")

  settings = jsonencode({
    commandToExecute = "powershell.exe -NoProfile -ExecutionPolicy Bypass -Command \"$compressed = [Convert]::FromBase64String('${base64gzip(file("${path.module}/scripts/Initialize-DataDisks.ps1"))}'); $memory = [IO.MemoryStream]::new($compressed); $gzip = [IO.Compression.GzipStream]::new($memory, [IO.Compression.CompressionMode]::Decompress); $reader = [IO.StreamReader]::new($gzip); $scriptText = $reader.ReadToEnd(); $configText = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('${base64encode(jsonencode({ data_disks = each.value.data_disks }))}')); Set-Content -LiteralPath 'C:\\Windows\\Temp\\Initialize-DataDisks.ps1' -Value $scriptText -Encoding UTF8; Set-Content -LiteralPath 'C:\\Windows\\Temp\\vmconfig.json' -Value $configText -Encoding UTF8; & 'C:\\Windows\\Temp\\Initialize-DataDisks.ps1' -ConfigPath 'C:\\Windows\\Temp\\vmconfig.json'\""
  })

  depends_on = [module.managed_disk]

  timeouts {
    create = "60m"
    update = "60m"
  }
}

output "resource_group_name" {
  value = local.resource_group_name
}

output "virtual_machines" {
  value = local.server_vm_ids
}

output "network_interfaces" {
  value = { for name, nic in module.network_interface : name => nic.id }
}
