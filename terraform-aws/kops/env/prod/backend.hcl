bucket       = "kops-tfstate-650694420361-ap-south-1"
key          = "kops/prod/terraform.tfstate"
region       = "ap-south-1"
profile      = "polukonda"
encrypt      = true
use_lockfile = true # S3 native locking: creates kops/prod/terraform.tfstate.tflock during plan/apply
