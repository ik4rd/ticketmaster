cloud_id           = "<cloud-id>"
folder_id          = "<folder-id>"
environment        = "dev"
zones              = ["ru-central1-a"]
subnet_cidrs       = { "ru-central1-a" = ["10.10.0.0/20"] }
nodes_per_zone     = 1
node_cores         = 4
node_memory_gb     = 8
backup_region      = "ru-1"
backup_bucket_name = "ticketmaster-dev-backups"
