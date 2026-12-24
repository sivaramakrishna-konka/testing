bucket       = "kops-tfstate-650694420361-ap-south-1"
key          = "kops/dev/terraform.tfstate"
region       = "ap-south-1"
profile      = "polukonda"
encrypt      = true
use_lockfile = true # S3 native locking: creates kops/dev/terraform.tfstate.tflock during plan/apply
