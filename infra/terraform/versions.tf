terraform {
  required_version = ">= 1.6.0"

  required_providers {
    yandex = {
      source  = "yandex-cloud/yandex"
      version = "0.263.0"
    }
  }

  backend "s3" {}
}

provider "yandex" {
  zone = var.zones[0]
}
