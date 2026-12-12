variable "name" {
  type = string
}

variable "location" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "storage_account_type" {
  type = string
}

variable "create_option" {
  type    = string
  default = "Empty"
}

variable "disk_size_gb" {
  type = number
}

variable "vm_id" {
  type = string
}

variable "lun" {
  type = number
}

variable "caching" {
  type    = string
  default = "None"
}

variable "tags" {
  type    = map(string)
  default = {}
}
