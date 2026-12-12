locals {
  environment_config_path = "${path.module}/environments/${var.environment}/environment.json"
  environment_config      = jsondecode(file(local.environment_config_path))

  server_files = fileset("${path.module}/environments/${var.environment}/servers", "*/vmconfig.json")
  servers = {
    for file_name in local.server_files :
    basename(dirname(file_name)) => jsondecode(file("${path.module}/environments/${var.environment}/servers/${file_name}"))
  }

  data_disks = merge([
    for server_name, server in local.servers : {
      for disk_name, disk in try(server.data_disks, {}) :
      "${server_name}/${disk_name}" => {
        server_name = server_name
        disk_name   = disk_name
        config      = disk
      }
    }
  ]...)
}
