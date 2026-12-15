cloud_id    = "<cloud-id>"
folder_id   = "<folder-id>"
environment = "prod"
zones       = ["ru-central1-a", "ru-central1-b", "ru-central1-d"]
subnet_cidrs = {
  "ru-central1-a" = ["10.20.0.0/20"]
  "ru-central1-b" = ["10.20.16.0/20"]
  "ru-central1-d" = ["10.20.32.0/20"]
}
node_count          = 6
postgres_disk_gb    = 200
postgres_host_count = 2
backup_bucket_name  = "ticketmaster-prod-backups"
