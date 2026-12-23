terraform {
  required_version = ">= 1.10.0"

  required_providers {
    yandex = {
      source  = "yandex-cloud/yandex"
      version = "0.127.0"
    }
    aws = {
      source  = "hashicorp/aws"
      version = "5.100.0"
    }
  }

  backend "s3" {}
}

provider "yandex" {
  cloud_id  = var.cloud_id
  folder_id = var.folder_id
  zone      = var.zones[0]
}

# Only the S3-compatible API of Selectel, with separate credentials from the state bucket.
provider "aws" {
  region                      = var.backup_region
  access_key                  = var.storage_access_key
  secret_key                  = var.storage_secret_key
  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_region_validation      = true
  skip_requesting_account_id  = true
  s3_use_path_style           = true
  endpoints {
    s3 = "https://s3.${var.backup_region}.storage.selcloud.ru"
  }
}
