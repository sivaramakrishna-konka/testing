# Commands log

Every command run for the lab, by date, with what it does.
Secrets (tokens, passwords) are never written here; `<...>` marks a placeholder.
Pure file-reading commands (`cat`, `grep`, `ls` on local files) are left out unless they show something useful.

## My notes

```bash
sudo tail -f /var/log/cloud-init-output.log     # on an EC2 machine: watch the first-boot (user-data) install live
```

---

## 2026-11-07: AWS key pair and EC2 scripts

```bash
# Is the AWS CLI installed?
aws --version

# Which SSH keys exist locally?
ls -la ~/.ssh/

# Which AWS account/user am I using?
aws sts get-caller-identity

# Which EC2 key pairs already exist in Mumbai?
aws ec2 describe-key-pairs --region ap-south-1 \
  --query 'KeyPairs[].[KeyName,KeyType,KeyFingerprint]' --output text

# Fingerprint of my local key (to compare with AWS)
ssh-keygen -lf ~/.ssh/id_ed25519.pub

# Upload my PUBLIC key to AWS as key pair "konka" (private key stays on my PC)
aws ec2 import-key-pair --region ap-south-1 --key-name konka \
  --public-key-material fileb://$HOME/.ssh/id_ed25519.pub \
  --tag-specifications 'ResourceType=key-pair,Tags=[{Key=Name,Value=konka}]'

# Latest AMI IDs, looked up through public SSM parameters (always current)
aws ssm get-parameter --region ap-south-1 \
  --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 \
  --query Parameter.Value --output text
aws ssm get-parameter --region ap-south-1 \
  --name /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
  --query Parameter.Value --output text

# Latest Docker Compose / Buildx release tag (follows GitHub's "latest" redirect)
curl -fsSLI -o /dev/null -w '%{url_effective}' https://github.com/docker/compose/releases/latest

# Check a bash script for syntax errors without running it
bash -n create-docker-host.sh
```

---

## 2026-11-10: default VPC, DNS, Docker host, GitLab login

```bash
# Default VPC and its default subnets in Mumbai
aws ec2 describe-vpcs --region ap-south-1 --filters Name=is-default,Values=true \
  --query 'Vpcs[0].[VpcId,CidrBlock]' --output text
aws ec2 describe-subnets --region ap-south-1 --filters Name=default-for-az,Values=true \
  --query 'Subnets[].[SubnetId,AvailabilityZone,MapPublicIpOnLaunch]' --output text

# My Route53 hosted zones (konka.tech = Z00031822SY89YI56U3A1)
aws route53 list-hosted-zones \
  --query 'HostedZones[].[Id,Name,Config.PrivateZone,ResourceRecordSetCount]' --output text

# Lab machines: status / menu
./ec2-lab.sh status
./ec2-lab.sh            # interactive menu (alias: lab)

# Docker was missing on the Docker host: was user-data passed? (it wasn't)
ssh ec2-user@docker.konka.tech 'sudo cat /var/lib/cloud/instance/user-data.txt; rpm -q docker'

# Copy the install script to the host and run it
scp install-docker.sh ec2-user@docker.konka.tech:
ssh ec2-user@docker.konka.tech 'sudo bash install-docker.sh'

# Amazon Linux only ships Docker 25: compare with upstream
curl -fsSL https://download.docker.com/linux/static/stable/x86_64/ | grep -o 'docker-[0-9.]*\.tgz' | sort -V | tail -3
ssh ec2-user@docker.konka.tech 'dnf list --showduplicates docker'

# Dry run: would Docker CE 29 from Docker's RHEL 9 repo install on AL2023? (--assumeno = change nothing)
ssh ec2-user@docker.konka.tech 'sudo dnf --repofrompath=dce,https://download.docker.com/linux/rhel/9/x86_64/stable \
  --setopt=dce.gpgcheck=0 --repo=amazonlinux --repo=dce --allowerasing --assumeno \
  install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin'

# Is the Docker service enabled after a reboot?
ssh ec2-user@docker.konka.tech 'systemctl is-enabled docker containerd; systemctl is-active docker'

# SSH aliases (in ~/.bash_aliases): dev / runner / lab
source ~/.bash_aliases

# GitLab CLI login (browser) and checks
glab auth login
glab auth status
glab api user                                        # who am I?
glab api 'groups?min_access_level=50'                # groups I own
glab api 'projects?membership=true&min_access_level=40'   # projects I maintain
glab api namespaces/devops/exists                    # is a group path free? (devops was taken)

# Creating a top-level group via API -> 403 on gitlab.com (must use the web UI)
glab api -X POST groups -f name=devops -f path=konka-devops -f visibility=private
```

---

## 2026-11-11: VS Code fix, backend + frontend, CI/CD

### VS Code re-downloading its WSL server

```bash
ls -la ~/.vscode-server/bin                 # one folder per server version
ls ~/.vscode-server/data/logs               # one folder per session
# Windows side: VS Code's own update log showed it auto-updated
grep -h 'update#' /mnt/c/Users/sivar/AppData/Roaming/Code/logs/*/main.log
# Fix: "update.mode": "manual" added to C:\Users\sivar\AppData\Roaming\Code\User\settings.json
```

### GitLab runner and group

```bash
glab api groups/147232852                                   # group konka-devops
glab api 'groups/147232852/runners?type=group_type'         # runners in the group
glab api runners/58938126                                   # one runner's details
```

### Backend: test on the Docker host (nothing runs on my PC)

```bash
# Copy the source to the Docker host
tar czf - --exclude=target backend | ssh ec2-user@docker.konka.tech 'mkdir -p ~/verify && tar xzf - -C ~/verify'

# Temporary MySQL + Redis on a throwaway network
docker network create verify-net
docker run -d --name verify-mysql --network verify-net \
  -e MYSQL_DATABASE=taskmanager -e MYSQL_USER=taskmanager -e MYSQL_PASSWORD=<test> -e MYSQL_ROOT_PASSWORD=<test> mysql:8.4
docker run -d --name verify-redis --network verify-net redis:8-alpine

# Build + unit tests + integration tests inside a Maven container
docker run --rm --network verify-net -v ~/verify/backend:/src -w /src -v verify-m2:/root/.m2 \
  -e DB_HOST=verify-mysql -e DB_PASSWORD=<test> -e REDIS_HOST=verify-redis \
  maven:3.9-eclipse-temurin-25 mvn -B -ntp verify

# Build the real image and check its health
docker build -t taskmgr-backend:verify .
docker run -d --name verify-backend --network verify-net -e DB_HOST=verify-mysql -e DB_PASSWORD=<test> \
  -e REDIS_HOST=verify-redis -e JWT_SECRET=<32+ chars> taskmgr-backend:verify
docker inspect -f '{{.State.Health.Status}}' verify-backend

# Clean up everything
docker rm -f verify-backend verify-mysql verify-redis; docker network rm verify-net
docker rmi taskmgr-backend:verify; docker volume rm verify-m2; sudo rm -rf ~/verify
```

### Frontend: test on the Docker host

```bash
tar czf - --exclude=node_modules --exclude=dist frontend | ssh ec2-user@docker.konka.tech 'tar xzf - -C ~/verify'
docker run --rm -v ~/verify/frontend:/app -w /app node:26-alpine \
  sh -c 'npm install && npm run lint && npm test && npm run build'
scp ec2-user@docker.konka.tech:verify/frontend/package-lock.json frontend/     # lockfile back to my PC

docker build -t taskmgr-frontend:verify .
docker run -d --name verify-frontend --network verify-net -p 8088:80 taskmgr-frontend:verify
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8088/healthz        # 200
curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8088/api/tasks      # 502 (no backend yet)
curl -sI http://localhost:8088/                                               # security headers
```

### Deploy access: runner -> Docker host

```bash
# Dedicated CI deploy key (not my personal key)
ssh-keygen -t ed25519 -N "" -C "gitlab-ci-deploy@konka-devops" -f ~/.config/ec2-lab/deploy_key

# Re-run on the existing host: adds private DNS docker-internal.konka.tech + runner SSH rule
./create-docker-host.sh

# Create user "deploy" on the Docker host with the deploy key
scp install-docker.sh ec2-user@docker.konka.tech:
ssh ec2-user@docker.konka.tech "sudo DEPLOY_PUBKEY='$(cat ~/.config/ec2-lab/deploy_key.pub)' bash install-docker.sh"

# Test from the runner, as a CI job would (key copied temporarily, deleted after)
ssh -i /tmp/dk deploy@docker-internal.konka.tech 'whoami; docker version'
ssh -i /tmp/dk deploy@docker.konka.tech true        # public name must time out (only private traffic allowed)
```

### GitLab projects and CI/CD variables

```bash
# Projects in group konka-devops
glab api -X POST projects -f name=task-manager-backend  -f path=task-manager-backend  -f namespace_id=147232852 -f visibility=private
glab api -X POST projects -f name=task-manager-frontend -f path=task-manager-frontend -f namespace_id=147232852 -f visibility=private

# Group variables (all projects); -F value=@file reads the value from a file
glab api -X POST groups/147232852/variables -f key=DEPLOY_HOST -f value=docker-internal.konka.tech
glab api -X POST groups/147232852/variables -f key=DEPLOY_USER -f value=deploy
glab api -X POST groups/147232852/variables -f key=SSH_PRIVATE_KEY -F value=@$HOME/.config/ec2-lab/deploy_key \
  -f variable_type=file -f protected=true

# Backend secrets: random, masked + protected (only main pipelines get them)
openssl rand -hex 24 > <file>
glab api -X POST projects/88807685/variables -f key=PROD_MYSQL_PASSWORD      -F value=@<file> -f protected=true -f masked=true
glab api -X POST projects/88807685/variables -f key=PROD_MYSQL_ROOT_PASSWORD -F value=@<file> -f protected=true -f masked=true
glab api -X POST projects/88807685/variables -f key=JWT_SECRET               -F value=@<file> -f protected=true -f masked=true
glab api groups/147232852/variables        # list (names/flags)
glab api projects/88807685/variables

# Validate .gitlab-ci.yml with GitLab before pushing
glab api -X POST projects/88807685/ci/lint -F content=@.gitlab-ci.yml
```

### Push the code

```bash
cd apps/task-manager/backend          # same for frontend
git init -b main
git config user.name "sivaramk"
git config user.email "konka.devops@gmail.com"
git config credential.https://gitlab.com.helper '!glab auth git-credential'    # push with my glab login
git remote add origin https://gitlab.com/konka-devops/task-manager-backend.git
git add -A
git commit -m "..."
git push -u origin main

glab api projects/88807685/protected_branches       # main must be protected (protected variables)
```

### Watch pipelines

```bash
glab api 'projects/88807685/pipelines?per_page=1'                 # latest pipeline
glab api projects/88807685/pipelines/<pipeline-id>/jobs           # its jobs
glab api projects/88807685/jobs/<job-id>/trace                    # a job's log
glab ci run -R konka-devops/task-manager-backend -b main          # start a pipeline by hand
```

### On the Docker host after deploy

```bash
docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'
docker network inspect taskmgr -f '{{range .Containers}}{{.Name}} {{end}}'
curl -s -o /dev/null -w '%{http_code}\n' http://docker.konka.tech/
```

---

## 2026-11-12: nightly auto-delete (AWS Lambda + EventBridge Scheduler)

```bash
# What can my AWS user do? (AdministratorAccess)
aws iam get-user --query User.UserName --output text
aws iam list-attached-user-policies --user-name demo --query 'AttachedPolicies[].PolicyName' --output text

# Install / update: IAM roles + Lambda + schedule (00:00 Asia/Kolkata)
./nightly-cleanup/nightly-cleanup.sh install

# Dry run: what would tonight delete?
./nightly-cleanup/nightly-cleanup.sh test

# Schedule, protected machines, last runs
./nightly-cleanup/nightly-cleanup.sh status

# Lambda settings
aws lambda get-function-configuration --function-name ec2-lab-nightly-cleanup \
  --query '{Runtime:Runtime,Timeout:Timeout,Env:Environment.Variables}'

# Day-to-day
./nightly-cleanup/nightly-cleanup.sh keep           # working late: protect running machines tonight only
./nightly-cleanup/nightly-cleanup.sh keep always    # protect every night
./nightly-cleanup/nightly-cleanup.sh unkeep
./nightly-cleanup/nightly-cleanup.sh run-now        # delete now (type DELETE to confirm)
./nightly-cleanup/nightly-cleanup.sh disable        # pause / enable to resume
./nightly-cleanup/nightly-cleanup.sh remove         # uninstall
```

## 2026-11-12: Azure setup check

```bash
# Are the Azure CLI, Terraform and standalone Bicep installed? (Bicep is built into az: `az bicep`)
which az terraform bicep

# Azure CLI version
az version

# Which Azure subscription/tenant am I logged into?
az account show
```

## 2026-11-13: Azure resource locks

```bash
# All resource locks in the subscription: name, level (lock type), notes
az lock list -o json --query "[].{name:name, level:level, notes:notes, id:id}"

# All resource groups in the subscription
az group list -o table
```

## 2026-11-13: Azure deployments (history in a resource group)

```bash
# Deployment history in rg-learn-arm: name, result, time, mode
az deployment group list -g rg-learn-arm --query "[].{name:name, state:properties.provisioningState, time:properties.timestamp, mode:properties.mode}" -o table

# Deployments in rg-explore (empty: everything there was created directly, not from a template)
az deployment group list -g rg-explore -o table

# One deployment's inputs, outputs, created resources and duration
az deployment group show -g rg-learn-arm -n lesson1-v1 --query "{parameters:properties.parameters, outputs:properties.outputs, resources:properties.outputResources[].id, duration:properties.duration}"
```

## 2026-11-17: konka.tech demo website (local preview)

```bash
# Wrap the demo page in a full HTML skeleton (doctype, head, body) so it renders properly as a standalone file
cd ~/ai-devops/website/demo
{ printf '<!doctype html>...<body style="margin:0">\n'; cat index.html; printf '\n</body>\n</html>\n'; } > preview.html

# Open the file in the default Windows browser from WSL (wslpath converts the Linux path to a Windows path)
explorer.exe "$(wslpath -w preview.html)"
```

```bash
# Rebuild the standalone preview after adding AI/ML projects (same wrap command as above)
cd ~/ai-devops/website/demo
{ printf '<!doctype html>...<body style="margin:0">\n'; cat index.html; printf '\n</body>\n</html>\n'; } > preview.html
```

```bash
# Open the demo in the default Windows browser (more reliable than explorer.exe; the "UNC paths" warning is harmless)
cmd.exe /c start "" "$(wslpath -w preview.html)"
```

## 2026-11-26: Terraform VPC module (terraform-aws/modules/vpc)

```bash
# Check formatting of the module (prints a diff if anything isn't fmt-clean)
terraform fmt -check -diff

# Download the AWS provider without configuring a backend (no state needed just to validate)
terraform init -backend=false -input=false

# Check syntax, types and references in the module
terraform validate

# Test: plan a scratch root module against the vpc module for each NAT mode (fake creds, no refresh, nothing created)
terraform plan -input=false -refresh=false -var mode=none     # 0 NAT GWs -> 24 resources
terraform plan -input=false -refresh=false -var mode=single   # 1 NAT GW  -> 27 resources
terraform plan -input=false -refresh=false -var mode=per_az   # 2 NAT GWs + per-AZ route tables -> 32 resources
terraform plan -input=false -refresh=false -var mode=single -var fl=s3   # flow logs to S3: no log group or IAM role
```

```bash
# kops layout: modules/ (reusable) -> kops/live (root module) -> kops/env/{dev,prod} (values + backend)
# Check formatting across all terraform-aws code
cd ~/ai-devops/terraform-aws && terraform fmt -recursive -check -diff

# Validate the live root module without touching the S3 backend
cd kops/live && terraform init -backend=false -input=false && terraform validate

# Test: offline plan of live with each env's tfvars (copy in scratchpad, local backend, fake creds)
terraform plan -input=false -refresh=false -var-file=../env/dev/terraform.tfvars    # 27 resources, 1 NAT
terraform plan -input=false -refresh=false -var-file=../env/prod/terraform.tfvars   # 32 resources, 2 NATs

# Real usage (once the state bucket exists and creds are set):
# terraform init -reconfigure -backend-config=../env/dev/backend.hcl
# terraform plan -var-file=../env/dev/terraform.tfvars -out=dev.tfplan && terraform apply dev.tfplan
```

```bash
# Renamed subnet tiers public/private -> web/app (vars, resources, route tables, tags, outputs), then re-checked
cd ~/ai-devops/terraform-aws && terraform fmt -recursive          # re-align = signs after the rename
cd modules/vpc && terraform init -backend=false && terraform validate
# Offline re-plan of kops/live with dev and prod tfvars -> still 27 / 32 resources, now aws_subnet.web/app etc.
```

```bash
# ---- Terraform state backend: S3 bucket with native locking, no DynamoDB (files in terraform-aws/bootstrap/) ----
P="--profile polukonda --region ap-south-1"; B=kops-tfstate-650694420361-ap-south-1

# Check: confirm which account/user the profile uses, and that no DynamoDB lock tables or buckets already exist
aws sts get-caller-identity --profile polukonda
aws dynamodb list-tables $P            # empty -> nothing to remove
aws s3api list-buckets $P

# Create the state bucket (LocationConstraint is required outside us-east-1)
aws s3api create-bucket --bucket $B --create-bucket-configuration LocationConstraint=ap-south-1 $P
# Versioning, so a corrupted state can be rolled back
aws s3api put-bucket-versioning --bucket $B --versioning-configuration Status=Enabled $P
# Default encryption SSE-S3 + bucket key
aws s3api put-bucket-encryption --bucket $B --server-side-encryption-configuration file://encryption.json $P
# Block all public access (state can contain secrets)
aws s3api put-public-access-block --bucket $B --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true $P
# Disable ACLs: the bucket owner owns all objects
aws s3api put-bucket-ownership-controls --bucket $B --ownership-controls 'Rules=[{ObjectOwnership=BucketOwnerEnforced}]' $P
# Bucket policy: deny non-HTTPS requests
aws s3api put-bucket-policy --bucket $B --policy file://bucket-policy.json $P
# Lifecycle: expire old state versions after 90 days (keep 10), abort failed uploads after 7 days
aws s3api put-bucket-lifecycle-configuration --bucket $B --lifecycle-configuration file://lifecycle.json $P
# Tags
aws s3api put-bucket-tagging --bucket $B --tagging 'TagSet=[{Key=Project,Value=kops},{Key=Purpose,Value=terraform-state},{Key=ManagedBy,Value=aws-cli}]' $P

# Least-privilege IAM policy for state + .tflock (created, NOT attached; polukonda is already admin)
aws iam create-policy --policy-name kops-terraform-state --description "Read/write kops Terraform state and S3 lock files" --policy-document file://iam-policy-tfstate.json $P

# Verify the bucket settings and the policy
aws s3api get-bucket-versioning --bucket $B $P
aws s3api get-bucket-encryption --bucket $B $P
aws s3api get-public-access-block --bucket $B $P
aws s3api get-bucket-policy-status --bucket $B $P          # IsPublic = False
aws iam get-policy --policy-arn arn:aws:iam::650694420361:policy/kops-terraform-state $P
# Test the policy without attaching it (expected: allowed / allowed / implicitDeny x3)
aws iam simulate-custom-policy --policy-input-list "$(cat iam-policy-tfstate.json)" --action-names s3:PutObject --resource-arns arn:aws:s3:::$B/kops/dev/terraform.tfstate --profile polukonda

# End-to-end test: init the real S3 backend for dev and plan (read-only; lock taken and released)
cd ~/ai-devops/terraform-aws/kops/live
terraform init -reconfigure -backend-config=../env/dev/backend.hcl
terraform plan -var-file=../env/dev/terraform.tfvars        # 27 to add; nothing applied
```

> Full Terraform command reference (init / fmt / validate / plan / apply / destroy / state, and how to start a new stack): see `~/ai-devops/terraform-aws/commands.md`

```bash
# Project runner script: finds every terraform-aws/<project> with live/ + env/, then runs init -> fmt -> validate -> plan -> apply/destroy
cd ~/ai-devops/terraform-aws && chmod +x tf.sh
bash -n tf.sh                      # syntax check
./tf.sh kops dev plan              # non-interactive test (read-only plan: 19 to add with NAT/flow logs/endpoints off)
printf '1\n1\n1\n' | ./tf.sh       # interactive menus test (project 1, env 1, action plan)
./tf.sh nope dev plan              # bad-input tests: unknown project / env / action fail with a clear message
printf 'no\n' | ./tf.sh kops dev apply   # apply path: answer "no" at the prompt -> cancelled, plan file cleaned up
```

```bash
# Alias "tfr" for the Terraform runner, plus Tab completion (project -> env -> action), added to ~/.bash_aliases
alias tfr='bash ~/ai-devops/terraform-aws/tf.sh'
source ~/.bash_aliases        # load it in the current terminal (new terminals pick it up automatically)
tfr                           # menus  |  tfr kops dev plan  |  tfr k<Tab> d<Tab> p<Tab>
```

## 2026-11-27: kops dev cluster spec (web subnets) + kops.sh

```bash
# Read the dev VPC's web subnets (ID, AZ, CIDR) from AWS, using the vpc_id from terraform output
cd ~/ai-devops/terraform-aws/kops/live && terraform output -raw vpc_id
aws ec2 describe-subnets --filters Name=vpc-id,Values=vpc-09cfe49622d4820c2 Name=tag:Tier,Values=web \
  --query 'Subnets[].[SubnetId,AvailabilityZone,CidrBlock]' --output text --profile polukonda --region ap-south-1

# Let kops 1.37 generate a reference spec without creating anything (--dry-run, local file state store)
KOPS_STATE_STORE=file:///tmp/kops-state kops create cluster --name dev.k8s.local --cloud aws \
  --zones ap-south-1a,ap-south-1b --control-plane-zones ap-south-1a --topology public --networking cilium \
  --network-id vpc-09cfe49622d4820c2 --subnets subnet-07dc10146934d41d4,subnet-0e6adcf8b7b3551a4 \
  --control-plane-size t3.medium --node-size t3.medium --node-count 2 --dry-run -o yaml

# Render the template from terraform output (no AWS changes)
cd ~/ai-devops/terraform-aws/kops/cluster && ./kops.sh dev render

# Validate the rendered spec: load it into a throwaway local state store, then preview (no --yes = nothing created)
KOPS_STATE_STORE=file:///tmp/kops-state kops create -f .build/dev/cluster.yaml
KOPS_STATE_STORE=file:///tmp/kops-state kops update cluster --name dev.k8s.local

# After adding ignore_tags to the provider: confirm Terraform sees no changes
tfr kops dev plan
```

```bash
# Alias "kr" for the kops runner, plus Tab completion (env -> action), added to ~/.bash_aliases
alias kr='bash ~/ai-devops/terraform-aws/kops/cluster/kops.sh'
source ~/.bash_aliases        # load it in the current terminal
kr                            # menus  |  kr dev render  |  kr d<Tab> r<Tab>
```

```bash
# BUG: kops.sh read stateStore as "s3" (split on ':' in s3://), so kops saved the spec to a LOCAL folder ~/ai-devops/s3.
# Nodes couldn't read their config → never joined → validate hung. Fixed value() in kops.sh + added a state-store check.
# Found it in the control-plane boot script (ConfigBase: s3/dev.k8s.local):
aws ec2 describe-launch-template-versions --launch-template-name control-plane-ap-south-1a.masters.dev.k8s.local \
  --versions '$Latest' --query 'LaunchTemplateVersions[0].LaunchTemplateData.UserData' --output text | base64 -d | grep ConfigBase

# Delete the broken cluster using that local state (preview first, then --yes), then remove the folder
kops delete cluster --name dev.k8s.local --state file:///home/konka/ai-devops/s3
kops delete cluster --name dev.k8s.local --state file:///home/konka/ai-devops/s3 --yes
rm -rf ~/ai-devops/s3
```

## 2026-12-15: EC2 key pair in the polukonda account (650694420361)

```bash
# Which account the default AWS credentials point at (it was 650694420361 / polukonda, which had no key pairs)
aws sts get-caller-identity
aws ec2 describe-key-pairs --region ap-south-1 --query 'KeyPairs[].KeyName' --output text

# Import the local SSH public key as key pair "konka" (the private key never leaves the laptop)
aws ec2 import-key-pair --region ap-south-1 --key-name konka \
  --public-key-material fileb://$HOME/.ssh/id_ed25519.pub
```

## 2026-12-15: MiniShop, checking the Docker host

```bash
# Is the Docker host running? (it was: t3a.xlarge, running)
aws ec2 describe-instances --region ap-south-1 \
  --filters Name=tag:Name,Values=docker-host Name=instance-state-name,Values=pending,running,stopped \
  --query 'Reservations[].Instances[].[InstanceId,State.Name,InstanceType,PublicIpAddress]' --output text

# Docker and Compose versions on the host, what's running, free memory
ssh ec2-user@docker.konka.tech 'docker version --format "{{.Server.Version}}"; docker compose version; docker ps; free -h'
```

## 2026-12-15: MiniShop first deploy on the dev server (alias `dev` = ssh ec2-user@docker.konka.tech)

```bash
# Copy the code to the server (node_modules/dist skipped; --delete removes files deleted locally)
cd ~/ai-devops/minishop
rsync -av --delete --exclude node_modules --exclude dist ./ ec2-user@docker.konka.tech:~/minishop/

# Build the images and start mongo -> product-service -> frontend (healthchecks set the order)
ssh ec2-user@docker.konka.tech 'cd ~/minishop && docker compose up -d --build'

# Are all containers healthy? What did product-service log at startup?
ssh ec2-user@docker.konka.tech 'cd ~/minishop && docker compose ps'
ssh ec2-user@docker.konka.tech 'cd ~/minishop && docker compose logs product-service'

# Test from the laptop: the page and the API through nginx
curl -I http://docker.konka.tech/
curl http://docker.konka.tech/api/products

# Why was the frontend "unhealthy"? Read the healthcheck's own output
# (answer: localhost -> ::1 in Alpine, nginx listens on IPv4 only; fixed by using 127.0.0.1)
ssh ec2-user@docker.konka.tech 'docker inspect minishop-frontend-1 --format "{{range .State.Health.Log}}{{.Output}}{{end}}"'
```

## 2026-12-15: MiniShop v2 (gateway + 6 services + 5 data stores)

```bash
# Generate the secrets file once (random passwords, file readable only by me)
cd ~/ai-devops/minishop
umask 077; for k in MYSQL_ROOT_PASSWORD MYSQL_PASSWORD POSTGRES_PASSWORD RABBITMQ_PASSWORD; do echo "$k=$(openssl rand -hex 24)"; done > .env
echo "JWT_SECRET=$(openssl rand -hex 32)" >> .env

# Copy to the dev server (plain -a keeps .env at 600; do NOT add --chmod=F600: images then can't read the code)
rsync -a --delete --exclude node_modules --exclude dist --exclude target ./ ec2-user@docker.konka.tech:~/minishop/

# Build all images, then start (databases -> services -> gateway -> frontend)
ssh ec2-user@docker.konka.tech 'cd ~/minishop && docker compose build'
ssh ec2-user@docker.konka.tech 'cd ~/minishop && docker compose up -d && docker compose ps'

# A container keeps restarting? Read its log (here: "Permission denied" -> file modes)
ssh ec2-user@docker.konka.tech 'cd ~/minishop && docker compose logs product-service | tail'

# End-to-end tests through the public URL
curl http://docker.konka.tech/api/products/categories
curl "http://docker.konka.tech/api/products?q=shoes"
curl http://docker.konka.tech/api/locations/pincode/500081
curl -X POST http://docker.konka.tech/api/auth/signup -H 'Content-Type: application/json' \
  -d '{"name":"Test User","email":"<email>","password":"<password>"}'
curl http://docker.konka.tech/api/cart -H 'X-User-Id: 1'          # spoofing attempt -> 401

# Follow one checkout through every service by its request ID
ssh ec2-user@docker.konka.tech 'cd ~/minishop && docker compose logs | grep <request-id>'
```

## 2026-12-15: MiniShop — all Indian PIN codes (GeoNames) + SSH after an IP change

```bash
# Download the full India postal code list (GeoNames, CC BY 4.0): 155,570 areas, 19,238 PINs
mkdir -p /tmp/geonames && cd /tmp/geonames
curl -O https://download.geonames.org/export/zip/IN.zip && unzip -o IN.zip

# Turn it into the compressed file the payment-service image ships (main post office first)
cd ~/ai-devops/minishop/payment-service
python3 tools/build_pincodes.py /tmp/geonames/IN.txt data/pincodes.json.gz

# SSH suddenly times out? My public IP changed; the security group only allows the old one.
curl -4 https://checkip.amazonaws.com                                     # my IP now
aws ec2 describe-security-groups --group-ids <docker-host-sg-id> \
  --query 'SecurityGroups[0].IpPermissions[?FromPort==`22`].IpRanges[].CidrIp'   # IP allowed
aws ec2 authorize-security-group-ingress --group-id <docker-host-sg-id> \
  --ip-permissions 'IpProtocol=tcp,FromPort=22,ToPort=22,IpRanges=[{CidrIp=<new-ip>/32}]'
aws ec2 revoke-security-group-ingress --group-id <docker-host-sg-id> --protocol tcp --port 22 --cidr <old-ip>/32

# "Network is unreachable": DNS gave an IPv6 address first; force IPv4
ssh -4 ec2-user@docker.konka.tech

# Deploy only the changed services
rsync -a --delete -e 'ssh -4' --exclude node_modules --exclude dist --exclude target ./ ec2-user@docker.konka.tech:~/minishop/
ssh -4 ec2-user@docker.konka.tech 'cd ~/minishop && docker compose up -d --build payment-service notification-worker frontend'

# Test
curl http://docker.konka.tech/api/locations/pincode/500072
```

## 2026-12-15: Lab firewall: allow ALL traffic (INGRESS=all in lab.conf)

```bash
# New lab.conf setting INGRESS=all|restricted, read by create-docker-host.sh / create-gitlab-runner.sh
# (flag: --ingress all). It applies when a machine is created.

# Apply it to the running Docker host's security group by hand: one rule, every protocol and port
aws ec2 authorize-security-group-ingress --group-id <docker-host-sg-id> \
  --ip-permissions 'IpProtocol=-1,IpRanges=[{CidrIp=0.0.0.0/0,Description=all-traffic-lab}]'
# ...and drop the per-port rules it replaces
for p in 22 80 443; do aws ec2 revoke-security-group-ingress --group-id <docker-host-sg-id> --protocol tcp --port $p --cidr 0.0.0.0/0; done

# What is actually reachable now = whatever listens on the host
ssh ec2-user@docker.konka.tech 'sudo ss -tlnH'
```

## 2026-12-15: MiniShop kind cluster (minishop/kind) on the dev server

```bash
# Run on the dev server (kind needs Docker; the laptop has none)
dev
cd ~/minishop/kind

./kind.sh install     # kind v0.33.0 + kubectl v1.37.4 -> /usr/local/bin, sha256 checked
./kind.sh create      # kind create cluster --config cluster.yaml --wait 5m, then waits for 3 Ready nodes
./kind.sh status      # kubectl get nodes / pods -A, docker ps of the node containers, docker stats
./kind.sh delete      # type "minishop" to confirm -> kind delete cluster --name minishop

# Handy
kind get clusters
kubectl --context kind-minishop get nodes -o wide
docker ps --filter label=io.x-k8s.kind.cluster=minishop     # each node is a container
```

## 2026-12-15: MiniShop kind cluster (minishop/kind) on the dev server

```bash
# Run on the dev server (kind needs Docker; the laptop has none)
dev
cd ~/minishop/kind

./kind.sh install     # kind v0.33.0 + kubectl v1.37.4 -> /usr/local/bin, sha256 checked
./kind.sh create      # kind create cluster --config cluster.yaml --wait 5m, then waits for 3 Ready nodes
./kind.sh status      # kubectl get nodes / pods -A, docker ps of the node containers, docker stats
./kind.sh delete      # type "minishop" to confirm -> kind delete cluster --name minishop

# Handy
kind get clusters
kubectl --context kind-minishop get nodes -o wide
docker ps --filter label=io.x-k8s.kind.cluster=minishop     # each node is a container
```

## 2026-12-15 — MiniShop k8s: plain YAML manifests (no kustomize)

```bash
# Layout: minishop/k8s/kind (cluster.yaml, kind.sh) + minishop/k8s/manifests (plain YAML)
# Sync the app (incl. k8s/) to the dev server; --delete removes the old kustomization.yaml files
rsync -a --delete --exclude node_modules --exclude dist --exclude target \
  -e "ssh -4 -i ~/.ssh/id_ed25519" minishop/ ec2-user@docker.konka.tech:~/minishop/

# On the server: validate without creating anything
kubectl --context kind-minishop apply -f ~/minishop/k8s/manifests -R --dry-run=client

# Images already loaded into the kind nodes (crictl = container runtime CLI inside a node)
docker exec minishop-control-plane crictl images | grep minishop

## 2026-12-15 — MiniShop k8s: one folder per service

```bash
# k8s/manifests/<service>/{namespace,config,secrets,deployment|statefulset,service}.yaml
# secrets.yaml = real passwords from .env (mode 600, never commit)
kubectl apply -f ~/minishop/k8s/manifests/frontend/namespace.yaml   # namespace first
kubectl apply -f ~/minishop/k8s/manifests -R --dry-run=client       # validate everything, create nothing
kubectl apply -f ~/minishop/k8s/manifests/cart/                     # one service
# CAREFUL: kubectl delete -f <folder>/ also deletes namespace minishop (= everything)
```

## 2026-12-15 — MiniShop k8s: kustomize version (k8s/kustomize)

```bash
# base/<service>/ (kustomization.yaml, deployment|statefulset, service, config.env, secrets.env) + overlays/kind
cd ~/minishop/k8s/kustomize
kubectl kustomize overlays/kind | less                              # render only
kubectl diff -k overlays/kind                                       # compare with the cluster
kubectl --context kind-minishop apply -k overlays/kind --dry-run=client
cd ../kind && ./kind.sh kdeploy                                     # deploy via kustomize
```

## 2026-12-15 — MiniShop k8s: Helm chart (k8s/helm)

```bash
cd ~/minishop/k8s/helm
helm lint ./minishop -f values-kind.yaml -f values-secrets.yaml
helm template minishop ./minishop -f values-kind.yaml -f values-secrets.yaml | less   # render only
helm --kube-context kind-minishop upgrade --install minishop ./minishop -n minishop --create-namespace \
  -f values-kind.yaml -f values-secrets.yaml --dry-run=client                         # no changes
# --set overrides: --set image.tag=1.0   --set services.payment.enabled=false
cd ../kind && ./kind.sh hdeploy        # real install (undeploy first if deployed another way)
```

## 2026-12-15 — MiniShop moved out of apps/

```bash
mv ~/ai-devops/apps/minishop ~/ai-devops/minishop     # laptop only; server path stays ~/minishop
cd ~/ai-devops/minishop && rsync -a --delete --exclude node_modules --exclude dist --exclude target \
  -e "ssh -4 -i ~/.ssh/id_ed25519" ./ ec2-user@docker.konka.tech:~/minishop/
```

## 2026-12-18 — MiniShop re-copied to the new dev server

```bash
# dev server was recreated today (empty home dir), so ~/minishop was gone
cd ~/ai-devops/minishop
rsync -ani --delete --exclude node_modules --exclude dist --exclude target ./ ec2-user@docker.konka.tech:~/minishop/   # dry run: showed everything missing
rsync -a  --delete --exclude node_modules --exclude dist --exclude target ./ ec2-user@docker.konka.tech:~/minishop/   # real copy (193 files, incl. .env 600)
ssh ec2-user@docker.konka.tech 'cd ~/minishop && ls && ls -l .env && find . -type f | wc -l'                            # verify
```

## 2026-12-18 — ec2-lab.sh: auto-copy MiniShop to a new docker-host

```bash
# lab.conf: DOCKER_SYNC_DIRS="$HOME/ai-devops/minishop"  (folders pushed to ~/<name> on the Docker host)
# ec2-lab.sh Create (new docker-host) now waits for SSH, then rsyncs those folders by itself.
cd ~/ai-devops/infra/ec2
./ec2-lab.sh sync          # push again by hand any time (menu option 8)
```

## 2026-12-18 — k9s added to install-docker.sh (Kubernetes tools)

```bash
# new docker-hosts get k9s at first boot (latest release, sha256 checked; pin with K9S_VERSION=v0.60.0)
# current server: install it now with the same 4 steps the script runs
v=v0.60.0; f=k9s_Linux_amd64.tar.gz
curl -fsSLO https://github.com/derailed/k9s/releases/download/$v/$f
curl -fsSL https://github.com/derailed/k9s/releases/download/$v/checksums.sha256 | grep " $f\$" | sha256sum -c -
tar -xzf $f k9s && sudo install -m 0755 k9s /usr/local/bin/k9s && rm -f $f k9s
k9s version --short
k9s -n minishop        # open the UI on namespace minishop (: to switch view, ? for help, q to quit)
```
```bash
# done for the current server (2026-12-18): copied the updated script, installed k9s only
scp install-docker.sh ec2-user@docker.konka.tech:~/      # updated script on the server
# + the 4 k9s steps above over ssh (checksum OK) -> k9s v0.60.0 in /usr/local/bin
# not re-running the whole install-docker.sh: it restarts Docker, which restarts the kind nodes
```

## 2026-12-19

```bash
# install-docker.sh now writes /etc/sysctl.d/99-kind-observability.conf on every new docker-host
# (Elasticsearch + kind/Fluent Bit). Check on a new server:
sysctl vm.max_map_count fs.inotify.max_user_watches fs.inotify.max_user_instances   # 262144 / 524288 / 512

# copy minishop (OTel agents in all 7 images, Go cart-service tracing code) to the docker-host
./ec2-lab.sh sync          # -> 194 files; server i-087f4ffe151c38af8 (t3a.xlarge, spot) showed the sysctl values above
```
```bash
# day 1 files (k8s/observability/obs.sh + metrics/kube-prometheus-stack.yaml) to the server
./ec2-lab.sh sync
```
```bash
# logging stack files (k8s/observability/logs/) to the server, then tested there with Docker (cluster untouched)
./ec2-lab.sh sync
# Elastic images: version list said 9.6.1, but the newest published image is 9.6.0 -> files use 9.6.0
# Fluent Bit: rendered the chart's ConfigMap and ran   fluent-bit --dry-run   -> "configuration test is successful"
# Logstash:   logstash -t -f pipeline.conf (with fake MINISHOP_ES_* env + dummy CA)   -> "Configuration OK"
# then fed 3 sample records (Go JSON, Java ECS JSON, plain text) through the filter -> fields as expected
```
```bash
# obs.sh now has a numbered menu (no arguments); tested on the server: passwords, unknown choice, quit,
# UI + Ctrl+C returns to the menu with no port-forward left behind
./ec2-lab.sh sync
cd ~/minishop/k8s/observability && ./obs.sh
```
```bash
# logs installed by the user: no logs in Elasticsearch. Diagnosis (read-only):
kubectl -n logging logs daemonset/fluent-bit --tail=15     # HTTP status=429 from minishop-ls-http:8080
kubectl -n logging logs minishop-ls-0 | grep -v codecs.json | grep -E "WARN|ERROR|Retrying"   # status: 403 on index minishop-logs-*
# as the ECK Logstash user: _security/user/_has_privileges -> logs-* and logstash-* allowed, minishop-logs-* not
# fix: data stream logs-minishop-kind (logstash.yaml + index-template.json), Fluent Bit scheduler.cap 60,
#      obs.sh sets yellow indices to 0 replicas. Re-tested: logstash -t OK, fluent-bit --dry-run OK
./ec2-lab.sh sync
```
```bash
# direct access: kind/cluster.yaml maps host 3000 -> Grafana NodePort 30300, 5601 -> Kibana NodePort 30561 (https),
# 16686 -> Jaeger NodePort 31686 (day 6). Needs cluster delete + create. Validated: kubectl apply --dry-run=server OK
# obs.sh bug fixed: background port-forwards started via the k() function survived "kill $pf"
kill 141762      # my own leftover port-forward (svc/minishop-es-http 19200) from the diagnosis
./ec2-lab.sh sync
```

## 2026-12-24 — `lab` alias on the dev server (via ec2-lab.sh sync)

```bash
# lab.conf: DOCKER_ALIASES=( 'lab=~/minishop/k8s/kind/kind.sh' )
# sync (and Create of a new docker-host) writes them to ~/.bashrc.d/ec2-lab.sh on the server;
# Amazon Linux's ~/.bashrc loads every file in ~/.bashrc.d at login
cd ~/ai-devops/infra/ec2
./ec2-lab.sh sync                                   # copies minishop + writes the aliases
ssh ec2-user@docker.konka.tech 'cat ~/.bashrc.d/ec2-lab.sh'   # check
# on the server (new login):  lab   |  lab status  |  lab deploy  |  lab --help
```

## 2026-12-24 — kind.sh menu stays open (like ec2-lab.sh)

```bash
cd ~/ai-devops/infra/ec2 && ./ec2-lab.sh sync      # push the new kind.sh to the dev server
# on the server:
lab                 # menu; after each action it comes back, q (or Ctrl+D) quits
lab status          # with an argument: runs once and exits, as before
```

## 2026-12-24 — `obs` alias (observability menu)

```bash
# lab.conf DOCKER_ALIASES += 'obs=~/minishop/k8s/observability/obs.sh'
./ec2-lab.sh sync        # rewrites ~/.bashrc.d/ec2-lab.sh on the server
# on the server: obs  (menu, stays open until q)  |  obs status  |  obs password
```

## 2026-12-24 — restore deleted kops dev tfstate (S3 versioning)

```bash
# kops/dev/terraform.tfstate got a delete marker at 12:37 UTC -> terraform saw no outputs
B=kops-tfstate-650694420361-ap-south-1; K=kops/dev/terraform.tfstate
# find the delete marker that is "latest" (it hides the real file)
M=$(aws s3api list-object-versions --bucket $B --prefix $K --profile polukonda \
  --query "DeleteMarkers[?Key=='$K' && IsLatest].VersionId|[0]" --output text)
# deleting the MARKER (by version id) makes the previous version current again
aws s3api delete-object --bucket $B --key $K --version-id "$M" --profile polukonda
# check: plan should say "No changes" (state matches the real VPC)
cd ~/ai-devops/terraform-aws/kops/live && terraform output vpc_id
terraform plan -var-file=../env/dev/terraform.tfvars
```

## 2026-12-26: verify direct access + logs on the new server
```bash
./ec2-lab.sh status                                   # docker-host running (t3a.xlarge spot), DNS docker.konka.tech ok
docker port minishop-control-plane                    # (on server) kind ports: 8080, 3000->30300 Grafana, 5601->30561 Kibana, 16686 Jaeger
curl -s http://docker.konka.tech:3000/api/health      # Grafana reachable directly -> 200
curl -sk https://docker.konka.tech:5601/api/status    # Kibana reachable directly (self-signed TLS) -> 200
# (on server, inside the ES pod, password from secret minishop-es-elastic-user)
curl -sk -u elastic:<password> https://localhost:9200/_cluster/health        # green
curl -sk -u elastic:<password> https://localhost:9200/logs-minishop-kind/_count   # docs arriving (56k)
```
