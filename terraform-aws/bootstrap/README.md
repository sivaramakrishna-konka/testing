# Bootstrap: Terraform state backend

Created once with the AWS CLI on 2026-11-26. It isn't managed by Terraform, because the backend has to exist before Terraform can use it.

| Item | Value |
|---|---|
| Bucket | `kops-tfstate-650694420361-ap-south-1` (ap-south-1) |
| Locking | S3 native (`use_lockfile = true`) → `<key>.tflock`. **No DynamoDB.** |
| Versioning | Enabled. Old state versions expire after 90 days (the 10 newest are always kept) |
| Encryption | SSE-S3 (AES256) + bucket key |
| Public access | Fully blocked; ACLs disabled (BucketOwnerEnforced) |
| Bucket policy | Denies non-HTTPS requests ([bucket-policy.json](bucket-policy.json)) |
| IAM policy | `arn:aws:iam::650694420361:policy/kops-terraform-state` ([iam-policy-tfstate.json](iam-policy-tfstate.json)), **not attached**. Attach it to a CI role or non-admin user when needed |

What the IAM policy allows: list `kops/*`, get/put state under `kops/*`, delete only `kops/*.tflock`. It **can't delete state files**.

Attach it later:
```bash
aws iam attach-role-policy --role-name <ci-role> \
  --policy-arn arn:aws:iam::650694420361:policy/kops-terraform-state --profile polukonda
```

Recover an older state version:
```bash
aws s3api list-object-versions --bucket kops-tfstate-650694420361-ap-south-1 --prefix kops/dev/ --profile polukonda
aws s3api get-object --bucket kops-tfstate-650694420361-ap-south-1 --key kops/dev/terraform.tfstate \
  --version-id <id> restored.tfstate --profile polukonda
```

Clear a stuck lock (only if a run crashed and nobody else is running):
```bash
terraform force-unlock <LOCK_ID>   # the ID is shown in the "Error acquiring the state lock" message
```
