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

variable "node_count" {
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

variable "postgres_disk_gb" {
  type = number
}

variable "postgres_host_count" {
  type = number
}

variable "backup_bucket_name" {
  type = string
}

variable "storage_access_key" {
  type      = string
  sensitive = true
  default   = null
}

variable "storage_secret_key" {
  type      = string
  sensitive = true
  default   = null
}
