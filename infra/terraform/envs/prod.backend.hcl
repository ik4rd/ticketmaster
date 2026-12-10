bucket         = "ticketmaster-tf-state"
key            = "prod/terraform.tfstate"
region         = "ru-central1"
endpoint       = "https://storage.yandexcloud.net"
skip_region_validation      = true
skip_credentials_validation = true
use_path_style = true
dynamodb_table = "ticketmaster-tf-locks-prod"
