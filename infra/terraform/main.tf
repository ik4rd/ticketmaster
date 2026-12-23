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

resource "yandex_resourcemanager_folder_iam_member" "ingress" {
  for_each  = toset(["load-balancer.admin", "vpc.publicAdmin"])
  folder_id = var.folder_id
  role      = each.key
  member    = "serviceAccount:${yandex_iam_service_account.cluster.id}"
}

resource "yandex_kubernetes_cluster" "main" {
  name        = "ticketmaster-${var.environment}"
  description = "Ticketmaster ${var.environment} Kubernetes cluster"
  network_id  = yandex_vpc_network.main.id

  master {
    version   = var.kubernetes_version
    public_ip = true
    dynamic "master_location" {
      for_each = local.subnet_by_zone
      content {
        zone      = master_location.key
        subnet_id = master_location.value
      }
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
  depends_on = [
    yandex_resourcemanager_folder_iam_member.cluster_editor,
    yandex_resourcemanager_folder_iam_member.nodes_editor,
    yandex_resourcemanager_folder_iam_member.ingress,
  ]
}

resource "yandex_kubernetes_node_group" "main" {
  for_each   = local.subnet_by_zone
  cluster_id = yandex_kubernetes_cluster.main.id
  name       = "ticketmaster-${var.environment}-workers-${each.key}"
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
      subnet_ids = [each.value]
    }
  }

  allocation_policy {
    location {
      zone = each.key
    }
  }

  scale_policy {
    fixed_scale {
      size = var.nodes_per_zone
    }
  }

  deploy_policy {
    max_unavailable = 1
    max_expansion   = 1
  }
}

# Barman owns retention: an age-only S3 rule could delete a required base backup or WAL.
resource "aws_s3_bucket" "backups" {
  bucket = var.backup_bucket_name
  lifecycle {
    prevent_destroy = true
  }
}
