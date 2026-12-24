terraform {
  required_version = ">= 1.10.0" # 1.10+ for S3 native state locking (use_lockfile)

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # Partial config: bucket/key/region come from env/<env>/backend.hcl
  #   terraform init -backend-config=../env/dev/backend.hcl
  backend "s3" {}
}

provider "aws" {
  region  = var.region
  profile = var.aws_profile # null -> default credential chain (env vars / CI role)

  default_tags {
    tags = var.common_tags
  }

  # kops tags the shared subnets it uses. Without this, every terraform apply
  # would strip those tags and kops would re-add them (endless fight).
  ignore_tags {
    keys         = ["SubnetType", "kubernetes.io/role/elb", "kubernetes.io/role/internal-elb"]
    key_prefixes = ["kubernetes.io/cluster/"]
  }
}
