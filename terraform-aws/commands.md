# Terraform commands: kops (dev / prod)

Every command runs from **`terraform-aws/kops/live`**. The environment is chosen by two files:
- `../env/<env>/backend.hcl`: **where** the state lives (`terraform init`)
- `../env/<env>/terraform.tfvars`: **what** values to use (`plan`, `apply`, `destroy`)

```bash
cd ~/ai-devops/terraform-aws/kops/live
ENV=dev        # or prod
```

---

## Quick way: `./tf.sh` (runs the whole flow for any project)

```bash
cd ~/ai-devops/terraform-aws
./tf.sh                       # menus: project -> env -> action   (alias: tfr, works from any folder, Tab-completes)
./tf.sh kops dev plan         # no menus
./tf.sh kops dev apply        # init -> fmt -> validate -> plan -> confirm -> apply saved plan -> outputs
./tf.sh kops prod destroy     # plan -destroy -> type 'prod' -> apply
./tf.sh kops dev output       # init + terraform output
```

Any folder with `live/` + `env/` appears in the project menu automatically. The manual commands are below.

---

## 0. The everyday flow

```bash
terraform init -reconfigure -backend-config=../env/$ENV/backend.hcl   # 1. connect to this env's state
terraform fmt -recursive ../..                                         # 2. tidy the code
terraform validate                                                     # 3. syntax and type check
terraform plan -var-file=../env/$ENV/terraform.tfvars -out=$ENV.tfplan # 4. preview and save the plan
terraform apply $ENV.tfplan                                            # 5. apply exactly that plan
```

---

## 1. Initialization: `terraform init`

`init` prepares a folder before anything else can run. It does three things:
1. **Backend:** connects to the S3 bucket and works out which state file (`key`) to use.
2. **Providers:** downloads the AWS provider into `.terraform/providers/` and records the exact version in `.terraform.lock.hcl`.
3. **Modules:** links `../../modules/vpc` into `.terraform/modules/`.

```bash
# Normal init for an environment
terraform init -backend-config=../env/$ENV/backend.hcl

# Switching env (dev <-> prod): ALWAYS use -reconfigure, or you stay connected to the old env's state
terraform init -reconfigure -backend-config=../env/$ENV/backend.hcl

# Moving existing state to a new backend (e.g. local -> S3, or a new bucket): copies the state across
terraform init -migrate-state -backend-config=../env/$ENV/backend.hcl

# Upgrade the provider to the newest version allowed by versions.tf (updates .terraform.lock.hcl)
terraform init -upgrade -backend-config=../env/$ENV/backend.hcl

# No backend at all: only for validate/fmt (CI lint jobs, or working on a module)
terraform init -backend=false
```

Re-run `init` when you:
- clone the repo or delete `.terraform/`
- switch env
- add or change a module `source`
- change the backend config or provider version

> Commit `.terraform.lock.hcl` (it pins provider versions for everyone). Never commit `.terraform/` or `*.tfstate`; `.gitignore` already excludes them.

---

## 2. Format: `terraform fmt`

Rewrites `.tf` and `.tfvars` files into the standard style (aligned `=`, 2-space indents).

```bash
terraform fmt                       # current folder only
terraform fmt -recursive ../..      # all of terraform-aws (modules + kops)
terraform fmt -check -recursive ../..          # changes nothing; exit code 3 if something isn't formatted (use in CI)
terraform fmt -check -diff -recursive ../..    # also shows what would change
```

---

## 3. Validate: `terraform validate`

Checks syntax, references, types and `validation {}` blocks. It doesn't contact AWS. It needs `init` first (with or without a backend).

```bash
terraform validate

# Validate the module on its own
cd ../../modules/vpc && terraform init -backend=false && terraform validate && cd -
```

---

## 4. Plan: `terraform plan`

Compares **code + tfvars** with the **state + real AWS** and shows what would change. It takes the S3 lock while it runs. Nothing is changed.

```bash
# Standard: preview and save the plan to a file
terraform plan -var-file=../env/$ENV/terraform.tfvars -out=$ENV.tfplan

# Override a single value without editing tfvars
terraform plan -var-file=../env/$ENV/terraform.tfvars -var='nat_gateway_mode=none'

# Only one resource or module (troubleshooting only; don't make this a habit)
terraform plan -var-file=../env/$ENV/terraform.tfvars -target=module.vpc.aws_nat_gateway.main

# Detect drift: what changed in AWS outside Terraform (console clicks, etc.)
terraform plan -var-file=../env/$ENV/terraform.tfvars -refresh-only

# Preview a destroy
terraform plan -destroy -var-file=../env/$ENV/terraform.tfvars -out=$ENV-destroy.tfplan

# Read a saved plan again
terraform show $ENV.tfplan
```

How to read the plan:

| Symbol | Meaning |
|---|---|
| `+` | create |
| `~` | update in place |
| `-/+` | **destroy and recreate** (check why!) |
| `-` | destroy |
| `<=` | read (data source) |

---

## 5. Apply: `terraform apply`

```bash
# Recommended: apply the saved plan. No prompt, and it applies exactly what you reviewed
terraform apply $ENV.tfplan

# Plan and apply in one step (shows the plan, then asks for "yes")
terraform apply -var-file=../env/$ENV/terraform.tfvars

# Skip the prompt: CI only, never against prod by hand
terraform apply -var-file=../env/$ENV/terraform.tfvars -auto-approve
```

> A saved plan becomes stale if the state changes after you made it. Terraform refuses to apply it, so just run `plan` again.

---

## 6. Destroy: `terraform destroy`

```bash
# Safest: plan the destroy, review it, then apply it
terraform plan -destroy -var-file=../env/$ENV/terraform.tfvars -out=$ENV-destroy.tfplan
terraform apply $ENV-destroy.tfplan

# Direct (shows what will be destroyed and asks for "yes")
terraform destroy -var-file=../env/$ENV/terraform.tfvars

# Destroy one resource only (e.g. remove the NAT to stop charges overnight)
terraform destroy -var-file=../env/$ENV/terraform.tfvars -target=module.vpc.aws_nat_gateway.main
```

> Before `destroy`, check which env you're connected to: `terraform init -reconfigure -backend-config=../env/$ENV/backend.hcl` and `echo $ENV`. The S3 state bucket isn't touched by `destroy`; it isn't managed by Terraform.
>
> Cheaper than destroying everything: set `nat_gateway_mode = "none"` and apply. That removes the NAT gateway and EIP, which are the only resources here that cost money by the hour.

---

## 7. Inspecting state and outputs

```bash
terraform output                         # all outputs (vpc_id, subnet IDs ...)
terraform output -raw vpc_id             # one value, no quotes (for scripts)
terraform output -json app_subnet_ids    # as JSON

terraform state list                     # every resource Terraform manages in this env
terraform state show 'module.vpc.aws_vpc.main'          # full attributes of one resource
terraform show                           # the whole state in readable form

terraform providers                      # which providers each module needs
terraform version
terraform console                        # interactive: try expressions, e.g. cidrsubnet("10.10.0.0/16", 8, 1)
```

## 8. Fixes and refactoring

```bash
# A crashed run left the lock behind ("Error acquiring the state lock"); first make sure nobody else is running
terraform force-unlock <LOCK_ID>

# Rename a resource in code without destroying it (or use a moved {} block in .tf)
terraform state mv 'module.vpc.aws_subnet.public[0]' 'module.vpc.aws_subnet.web[0]'

# Stop managing a resource but leave it in AWS
terraform state rm 'module.vpc.aws_flow_log.main[0]'

# Bring an existing AWS resource under Terraform
terraform import 'module.vpc.aws_vpc.main' vpc-0abc123

# Recreate a resource on the next apply (replaces the old `taint`)
terraform apply -var-file=../env/$ENV/terraform.tfvars -replace='module.vpc.aws_nat_gateway.main[0]'

# Pull a copy of the remote state (backup before risky state surgery)
terraform state pull > backup-$ENV-$(date +%F).tfstate
```

## 9. Debugging

```bash
TF_LOG=DEBUG terraform plan -var-file=../env/$ENV/terraform.tfvars 2> debug.log   # detailed provider and API logs
TF_LOG=           # turn logging off again
```

---

## Starting a new project or stack from scratch

Example: a new stack `eks`, following the same layout as `kops`.

```bash
cd ~/ai-devops/terraform-aws
mkdir -p eks/live eks/env/dev eks/env/prod
```

1. **`eks/live/versions.tf`**: `required_version`, `required_providers`, an empty `backend "s3" {}`, and the `provider "aws"` block (copy it from kops).
2. **`eks/live/main.tf`**: `module "..." { source = "../../modules/<name>" ... }`.
3. **`eks/live/variables.tf` and `outputs.tf`**.
4. **`eks/env/dev/backend.hcl`**: same bucket, **new key**:
   ```hcl
   bucket       = "kops-tfstate-650694420361-ap-south-1"
   key          = "eks/dev/terraform.tfstate"      # <- unique per stack and env
   region       = "ap-south-1"
   profile      = "polukonda"
   encrypt      = true
   use_lockfile = true
   ```
5. **`eks/env/dev/terraform.tfvars`**: the values.
6. Then:
   ```bash
   cd eks/live
   terraform init -backend-config=../env/dev/backend.hcl
   terraform fmt -recursive ../.. && terraform validate
   terraform plan -var-file=../env/dev/terraform.tfvars -out=dev.tfplan
   terraform apply dev.tfplan
   ```

> The IAM policy `kops-terraform-state` only covers `kops/*` keys. You're admin, so a new stack works for you anyway, but add `eks/*` to the policy before a CI role uses it.

A brand-new AWS account needs the state bucket first. Use the CLI steps in [bootstrap/README.md](bootstrap/README.md) (chicken-and-egg: Terraform can't store its state in a bucket that doesn't exist yet).
