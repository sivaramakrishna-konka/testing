# kops

```
terraform-aws/
├── modules/vpc/          # reusable code
└── kops/
    ├── live/             # root module: calls ../../modules/*, no hard-coded values
    └── env/
        ├── dev/          # backend.hcl (state location) + terraform.tfvars (values)
        └── prod/
```

All commands run from `kops/live`. State is stored in S3 bucket `kops-tfstate-650694420361-ap-south-1` with one key per env and S3 native locking (no DynamoDB); see [../bootstrap](../bootstrap/README.md). Uses AWS profile `polukonda`.

```bash
cd terraform-aws/kops/live

# dev
terraform init -reconfigure -backend-config=../env/dev/backend.hcl
terraform plan  -var-file=../env/dev/terraform.tfvars -out=dev.tfplan
terraform apply dev.tfplan

# prod
terraform init -reconfigure -backend-config=../env/prod/backend.hcl
terraform plan  -var-file=../env/prod/terraform.tfvars -out=prod.tfplan
terraform apply prod.tfplan
```

> Always pass `-reconfigure` when switching environments. Without it, `init` points at the previous environment's state.

| Setting   | dev            | prod            |
|-----------|----------------|-----------------|
| VPC CIDR  | 10.10.0.0/16   | 10.20.0.0/16    |
| NAT       | `single`       | `per_az`        |
| Flow logs | 3 days         | 30 days         |
