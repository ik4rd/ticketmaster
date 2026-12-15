locals {
  subnet_by_zone = {
    for zone in var.zones : zone => yandex_vpc_subnet.main[zone].id
  }
}

resource "yandex_vpc_network" "main" {
  name = "ticketmaster-${var.environment}"
}

resource "yandex_vpc_subnet" "main" {
  for_each       = toset(var.zones)
  name           = "ticketmaster-${var.environment}-${each.key}"
  zone           = each.key
  network_id     = yandex_vpc_network.main.id
  v4_cidr_blocks = var.subnet_cidrs[each.key]
}

resource "yandex_iam_service_account" "cluster" {
  name      = "ticketmaster-${var.environment}-cluster"
  folder_id = var.folder_id
}

resource "yandex_iam_service_account" "nodes" {
  name      = "ticketmaster-${var.environment}-nodes"
  folder_id = var.folder_id
}

resource "yandex_resourcemanager_folder_iam_member" "cluster_editor" {
  folder_id = var.folder_id
  role      = "k8s.clusters.agent"
  member    = "serviceAccount:${yandex_iam_service_account.cluster.id}"
}

resource "yandex_resourcemanager_folder_iam_member" "nodes_editor" {
  folder_id = var.folder_id
  role      = "container-registry.images.puller"
  member    = "serviceAccount:${yandex_iam_service_account.nodes.id}"
}

resource "yandex_iam_service_account" "storage" {
  name      = "ticketmaster-${var.environment}-storage"
  folder_id = var.folder_id
}

resource "yandex_resourcemanager_folder_iam_member" "storage_editor" {
  folder_id = var.folder_id
  role      = "storage.editor"
  member    = "serviceAccount:${yandex_iam_service_account.storage.id}"
}

resource "yandex_iam_service_account_static_access_key" "storage" {
  service_account_id = yandex_iam_service_account.storage.id
  description        = "Object Storage backup access for ${var.environment}"
}

resource "yandex_kubernetes_cluster" "main" {
  name        = "ticketmaster-${var.environment}"
  description = "Ticketmaster ${var.environment} Kubernetes cluster"
  network_id  = yandex_vpc_network.main.id

  master {
    version   = var.kubernetes_version
    public_ip = true
    zonal {
      zone      = var.zones[0]
      subnet_id = yandex_vpc_subnet.main[var.zones[0]].id
    }
    maintenance_policy {
      auto_upgrade = true
      maintenance_window {
        start_time = "02:00"
        duration   = "3h"
      }
    }
  }

  service_account_id      = yandex_iam_service_account.cluster.id
  node_service_account_id = yandex_iam_service_account.nodes.id
  network_policy_provider = "CALICO"
  release_channel         = "STABLE"
}

resource "yandex_kubernetes_node_group" "main" {
  cluster_id = yandex_kubernetes_cluster.main.id
  name       = "ticketmaster-${var.environment}-workers"
  version    = var.kubernetes_version

  instance_template {
    platform_id = "standard-v3"
    resources {
      cores  = var.node_cores
      memory = var.node_memory_gb
    }
    boot_disk {
      type = "network-ssd"
      size = 64
    }
    network_interface {
      nat        = true
      subnet_ids = [for zone in var.zones : yandex_vpc_subnet.main[zone].id]
    }
  }

  allocation_policy {
    dynamic "location" {
      for_each = var.zones
      content {
        zone      = location.value
        subnet_id = yandex_vpc_subnet.main[location.value].id
      }
    }
  }

  scale_policy {
    fixed_scale {
      size = var.node_count
    }
  }

  deploy_policy {
    max_unavailable = 1
    max_expansion   = 1
  }
}

resource "yandex_mdb_postgresql_cluster" "main" {
  name        = "ticketmaster-${var.environment}-postgres"
  environment = var.environment == "prod" ? "PRODUCTION" : "PRESTABLE"
  network_id  = yandex_vpc_network.main.id

  config {
    version = 17
    resources {
      resource_preset_id = var.environment == "prod" ? "s2.medium" : "s2.micro"
      disk_type_id       = "network-ssd"
      disk_size          = var.postgres_disk_gb
    }
    postgresql_config = {
      default_transaction_isolation = "TRANSACTION_ISOLATION_READ_COMMITTED"
      synchronous_commit            = "ON"
    }
  }

  dynamic "host" {
    for_each = range(var.postgres_host_count)
    content {
      zone      = var.zones[host.key % length(var.zones)]
      subnet_id = yandex_vpc_subnet.main[var.zones[host.key % length(var.zones)]].id
    }
  }
}

resource "yandex_storage_bucket" "backups" {
  bucket                = var.backup_bucket_name
  access_key            = yandex_iam_service_account_static_access_key.storage.access_key
  secret_key            = yandex_iam_service_account_static_access_key.storage.secret_key
  default_storage_class = "STANDARD"
  max_size              = var.environment == "prod" ? 5000000000000 : 10000000000

  lifecycle_rule {
    id      = "retain-thirty-days"
    enabled = true
    expiration {
      days = 30
    }
  }
}
