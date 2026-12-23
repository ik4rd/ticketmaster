variable "cloud_id" {
  type        = string
  description = "Yandex Cloud cloud ID"
}

variable "folder_id" {
  type        = string
  description = "Yandex Cloud folder ID"
}

variable "environment" {
  type = string
}

variable "kubernetes_version" {
  type    = string
  default = "1.30"
}

variable "zones" {
  type = list(string)
}

variable "subnet_cidrs" {
  type = map(list(string))
}

variable "nodes_per_zone" {
  type = number
}

variable "node_cores" {
  type    = number
  default = 4
}

variable "node_memory_gb" {
  type    = number
  default = 16
}

variable "backup_region" {
  type = string
}

variable "backup_bucket_name" {
  type = string
}

variable "storage_access_key" {
  type      = string
  sensitive = true
}

variable "storage_secret_key" {
  type      = string
  sensitive = true
}
