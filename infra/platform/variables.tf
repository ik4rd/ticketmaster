variable "cluster_endpoint" {
  type = string
}

variable "cluster_ca_certificate" {
  type      = string
  sensitive = true
}

variable "cluster_token" {
  type      = string
  sensitive = true
}

variable "monitoring_values_file" {
  type = string
}

variable "environment" {
  type = string
}
