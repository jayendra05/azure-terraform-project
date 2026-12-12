variable "vm_name" {
  type = string
}

variable "computer_name" {
  type = string
}

variable "vm_size" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "network_interface_id" {
  type = string
}

variable "admin_username" {
  type = string
}

variable "admin_password" {
  type      = string
  sensitive = true
}

variable "image_publisher" {
  type = string
}

variable "image_offer" {
  type = string
}

variable "image_sku" {
  type = string
}

variable "image_version" {
  type    = string
  default = "latest"
}

variable "os_disk_name" {
  type = string
}

variable "os_disk_caching" {
  type    = string
  default = "ReadWrite"
}

variable "os_disk_storage_type" {
  type    = string
  default = "StandardSSD_LRS"
}

variable "tags" {
  type    = map(string)
  default = {}
}
