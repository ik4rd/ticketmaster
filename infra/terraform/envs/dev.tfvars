cloud_id            = "<cloud-id>"
folder_id           = "<folder-id>"
environment         = "dev"
zones               = ["ru-central1-a"]
subnet_cidrs        = { "ru-central1-a" = ["10.10.0.0/20"] }
node_count          = 1
postgres_disk_gb    = 20
postgres_host_count = 1
backup_bucket_name  = "ticketmaster-dev-backups"
