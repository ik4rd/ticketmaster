cloud_id    = "<cloud-id>"
folder_id   = "<folder-id>"
environment = "prod"
zones       = ["ru-central1-a", "ru-central1-b", "ru-central1-d"]
subnet_cidrs = {
  "ru-central1-a" = ["10.20.0.0/20"]
  "ru-central1-b" = ["10.20.16.0/20"]
  "ru-central1-d" = ["10.20.32.0/20"]
}
nodes_per_zone     = 2
node_cores         = 8
node_memory_gb     = 16
backup_region      = "ru-1"
backup_bucket_name = "ticketmaster-prod-backups"
