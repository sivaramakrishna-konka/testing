# Lesson 1: Azure Resource Manager (ARM) and how deployments work

## Concepts

**Azure Resource Manager (ARM)** is the single front door to Azure. The portal, `az` CLI, PowerShell,
Bicep, Terraform and the SDKs all send REST requests to ARM, and ARM passes them to the
**resource provider** that owns the resource type (e.g. `Microsoft.Storage`, `Microsoft.Compute`).

```
you (portal / az / Bicep / Terraform)
        │  REST request
        ▼
Azure Resource Manager  ── checks auth (Entra ID), RBAC, Azure Policy, locks
        │
        ▼
Resource provider (Microsoft.Storage, Microsoft.Network, ...)
```

Every resource has an **ID** that shows where it lives:
```
/subscriptions/<sub-id>/resourceGroups/<rg>/providers/Microsoft.Storage/storageAccounts/<name>
```

**Deployment scopes**: a template is deployed *at* a scope:

| Scope | Command | Typical use |
|---|---|---|
| Resource group | `az deployment group create` | Most resources |
| Subscription | `az deployment sub create` | Create resource groups, policies, budgets |
| Management group | `az deployment mg create` | Org-wide policies |
| Tenant | `az deployment tenant create` | Management groups themselves |

**ARM template**: a JSON file describing the *desired state*. Sections:

| Section | Purpose |
|---|---|
| `$schema`, `contentVersion` | Template format / your version |
| `parameters` | Inputs at deploy time |
| `variables` | Computed values reused inside |
| `resources` | What to create: `type`, `apiVersion`, `name`, `location`, `properties` |
| `outputs` | Values returned after deployment |

Expressions go in `"[ ... ]"` and use template functions: `parameters()`, `variables()`,
`resourceGroup()`, `uniqueString()`, `concat()`, `reference()`.

**Key behaviours**
- **Declarative and idempotent**: deploying the same template twice changes nothing.
- **What-if**: preview the changes before deploying.
- **Deployment history**: every deployment is saved on its scope (up to 800 per RG).
- **Modes**: `Incremental` (default) leaves resources that aren't in the template alone;
  `Complete` **deletes** resources in the RG that aren't in the template.

Open [azuredeploy.json](azuredeploy.json) and read it next to the table above before you start.

---

## Lab: you run these

Run everything from this folder:
```bash
cd ~/ai-devops/azure/01-arm
```

### Step 1: Check your context
```bash
az account show -o table
az account list-locations --query "[?metadata.geographyGroup=='Asia Pacific'].{name:name, display:displayName}" -o table
```
You should see your subscription, and `centralindia` in the location list.

### Step 2: Create a resource group
```bash
az group create --name rg-learn-arm --location centralindia --tags purpose=learning
```
Look at the `id` in the output. It follows the resource ID format above.

### Step 3: Validate the template
```bash
az deployment group validate \
  --resource-group rg-learn-arm \
  --template-file azuredeploy.json \
  --parameters storagePrefix=konka
```
This checks syntax and parameters only. Nothing gets created.

### Step 4: Preview with what-if
```bash
az deployment group what-if \
  --resource-group rg-learn-arm \
  --template-file azuredeploy.json \
  --parameters storagePrefix=konka
```
Expect one `+ Create` line for a storage account.

### Step 5: Deploy
```bash
az deployment group create \
  --resource-group rg-learn-arm \
  --name lesson1-v1 \
  --template-file azuredeploy.json \
  --parameters storagePrefix=konka
```

### Step 6: Inspect the result
```bash
# Deployment history on the resource group
az deployment group list -g rg-learn-arm -o table

# Outputs of your deployment
az deployment group show -g rg-learn-arm -n lesson1-v1 --query properties.outputs

# The resource itself
az resource list -g rg-learn-arm -o table
```
**Portal:** open Resource groups → `rg-learn-arm` → **Settings → Deployments**. Click
`lesson1-v1` and look at Inputs, Outputs and Template.

### Step 7: Idempotency
Run the Step 5 command again but with `--name lesson1-v2`. Nothing changes, because the state already matches.

### Step 8: Change something
```bash
az deployment group what-if -g rg-learn-arm -f azuredeploy.json \
  -p storagePrefix=konka skuName=Standard_GRS
```
What-if shows `~ Modify` with `sku.name: "Standard_LRS" => "Standard_GRS"`. Deploy it:
```bash
az deployment group create -g rg-learn-arm -n lesson1-v3 -f azuredeploy.json \
  -p storagePrefix=konka skuName=Standard_GRS
```

### Step 9: Export what ARM sees
```bash
az group export --name rg-learn-arm > exported.json
```
Compare `exported.json` with your template. ARM can generate a template from existing
resources, but the result is noisy. You'll see why people prefer writing Bicep by hand.

### Step 10: Clean up
```bash
az group delete --name rg-learn-arm --yes --no-wait
az group list -o table     # run again after a minute; rg-learn-arm disappears
```
Deleting the resource group deletes everything inside it.

---

## Deep dive A: What's inside a resource group (portal tour)

Create a group to explore (free while empty):
```bash
az group create -n rg-explore -l centralindia --tags purpose=learning owner=konka
```
Portal: **Resource groups → rg-explore**.

### Top toolbar
| Button | What it does | CLI |
|---|---|---|
| **+ Create** | Opens Marketplace to add a resource into this group | `az <service> create -g rg-explore ...` |
| **Manage view** | Choose list columns, group by type or location | – |
| **Delete resource group** | Deletes the group and **everything inside it** | `az group delete -n rg-explore` |
| **Export to CSV / Open query** | Export the list, or open it in Azure Resource Graph Explorer | `az graph query -q "Resources \| where resourceGroup == 'rg-explore'"` |
| **Assign tags** | Tag selected resources | `az tag update` |
| **Move** | Move resources to another RG, subscription or region | `az resource move` |

### Left menu
**Overview**: Essentials (subscription, location, deployment count, tags), the Resources tab and Advisor recommendations.
The group's location only says where its **metadata** is stored. Resources inside can be in any region.
```bash
az group show -n rg-explore
az resource list -g rg-explore -o table
```

**Activity log**: audit trail of every create, update and delete (who, when, result). Kept for 90 days.
```bash
az monitor activity-log list -g rg-explore --offset 1d -o table
```

**Access control (IAM)**: RBAC role assignments at this scope. Roles granted here apply to every resource inside.
**Check access** shows what a user or identity can do.
```bash
az role assignment list -g rg-explore -o table
```

**Tags**: name/value pairs for cost, ownership and automation. Tags on the group are **not inherited** by its resources
unless an Azure Policy copies them down.
```bash
az group update -n rg-explore --tags purpose=learning owner=konka env=lab
```

**Resource visualizer**: diagram of the group's resources and how they connect.

**Events**: Event Grid reacts to changes in the group (e.g. a resource is created, so a Function runs).

**Settings**
| Option | What it is | CLI |
|---|---|---|
| **Deployments** | History of every template deployment (see Deep dive C) | `az deployment group list -g rg-explore -o table` |
| **Deployment stacks** | Manage a set of resources as one unit (Bicep lesson) | `az stack group list -g rg-explore` |
| **Security** | Defender for Cloud recommendations | – |
| **Policies** | Azure Policy assignments and compliance | `az policy assignment list -g rg-explore` |
| **Properties** | Resource ID, location, provisioning state | `az group show -n rg-explore --query id` |
| **Locks** | Protect against delete or change (see Deep dive B) | `az lock list -g rg-explore` |

**Cost Management**: Cost analysis, Budgets and Advisor recommendations for this group.

**Monitoring**: Alerts, Metrics, Logs, Workbooks and Insights (Azure Monitor views of the resources inside).

**Automation → Export template**: generates an ARM/Bicep template from what exists (same as Step 9).

---

## Deep dive B: Resource locks

A lock is a resource itself (`Microsoft.Authorization/locks`) with three properties:

| Property | Required | Example |
|---|---|---|
| **name** | yes, any label you choose (it changes nothing) | `protect-lab` |
| **level** (the lock type) | yes, one of two values | `CanNotDelete` or `ReadOnly` |
| **notes** | optional | `Prevent accidental delete` |

Don't use the lock type as the name (e.g. a lock named `CanNotDelete`): it makes the name and the type hard to tell apart.

### The two lock types
| Portal shows | API/CLI value | Meaning |
|---|---|---|
| **Delete** | `CanNotDelete` | **"No delete"**: reads and changes allowed, deleting blocked |
| **Read-only** | `ReadOnly` | Look only: changes **and** deletes blocked |

| Action | No lock | CanNotDelete | ReadOnly |
|---|---|---|---|
| View resources | ✅ | ✅ | ✅ |
| Create new resources in the RG | ✅ | ✅ | ❌ |
| Change settings (tags, SKU, scaling) | ✅ | ✅ | ❌ |
| Delete | ✅ | ❌ | ❌ |

### Rules
- A lock on a resource group protects **every resource inside it**. Locks pass down to child scopes.
- Locks apply to **everyone**, including Owners. To delete, remove the lock first.
- Managing locks needs `Owner`, `User Access Administrator`, or a role with `Microsoft.Authorization/locks/*`.
- Locks only control **configuration changes made through ARM**. Data inside resources (blobs, DB rows) is not affected.

### ReadOnly side effects
ReadOnly blocks **every write request** to ARM (PUT, PATCH, DELETE and POST), including some that don't look like edits:
- **Storage account:** you can't list the access keys (that's a POST), so apps that use the keys can break.
- **VM:** you can't start, stop or restart it.
- **App Service:** you can't scale it, and some portal pages fail to load.
- **Tags:** you can't add them.

**Use CanNotDelete** for production RGs (most common). Use **ReadOnly** rarely, for things that must never change.

### In CLI, JSON and Bicep
```bash
az lock create --name protect-lab -g rg-explore --lock-type CanNotDelete --notes "Prevent accidental delete"
az lock list -g rg-explore -o table
az lock delete --name protect-lab -g rg-explore
```
```json
{ "name": "protect-lab", "level": "CanNotDelete", "notes": "Prevent accidental delete" }
```
```bicep
resource lock 'Microsoft.Authorization/locks@2020-05-01' = {
  name: 'protect-lab'
  properties: {
    level: 'CanNotDelete'   // or 'ReadOnly'
    notes: 'Prevent accidental delete'
  }
}
```

### Exercise 1: CanNotDelete
```bash
az lock create -n no-delete -g rg-explore --lock-type CanNotDelete
az group delete -n rg-explore --yes           # FAILS: the error names the lock
az lock delete -n no-delete -g rg-explore
```

### Exercise 2: ReadOnly
```bash
az lock create --name freeze -g rg-explore --lock-type ReadOnly
az group update -n rg-explore --tags env=test # FAILS: ScopeLocked
az lock delete --name freeze -g rg-explore
az group update -n rg-explore --tags env=test # works now
```
Check **Activity log** afterwards. The lock creation and the failed attempts are all recorded.

---

## Deep dive C: Deployments inside a resource group

A **deployment** is the saved record of one template run. Every `az deployment group create`, Bicep deploy, or portal
"Review + create" adds an entry under **Settings → Deployments**: what was deployed, with which inputs, and whether it worked.

### Real example from this lab: `lesson1-v1` in `rg-learn-arm`
| Part | Value |
|---|---|
| Name | `lesson1-v1` (from `--name`) |
| State | Succeeded |
| Mode | Incremental |
| Duration | about 35 seconds |
| Inputs (parameters) | `storagePrefix=konka`, `skuName=Standard_LRS`, `location=centralindia` |
| Outputs | `storageName = konka76vjcui44goqk`, `blobEndpoint = https://konka76vjcui44goqk.blob.core.windows.net/` |
| Resources created | storage account `konka76vjcui44goqk` |
| Template | a copy of `azuredeploy.json` is stored with it |

### Deployment vs resource
- A **resource** is the real thing (the storage account). A **deployment** is the record of the operation.
- Deleting a deployment from history **does not delete** the resources it created.
- `rg-explore` has no deployments because the group and lock were made with direct `az` commands, not a template.

### Why it matters
1. **Troubleshooting:** a failed deployment shows exactly which resource failed and the error message.
2. **Audit:** what was deployed, when, with which parameters.
3. **Outputs:** later steps or pipelines can read values (names, endpoints).
4. **Redeploy:** the portal can redeploy a past deployment with the same template.
5. **Limit:** up to 800 per resource group. Azure removes old ones automatically as you get close.

```bash
# History
az deployment group list -g rg-learn-arm \
  --query "[].{name:name, state:properties.provisioningState, time:properties.timestamp, mode:properties.mode}" -o table

# One deployment: inputs, outputs, created resources, duration
az deployment group show -g rg-learn-arm -n lesson1-v1 \
  --query "{parameters:properties.parameters, outputs:properties.outputs, resources:properties.outputResources[].id, duration:properties.duration}"
```
Portal: **rg-learn-arm → Settings → Deployments → lesson1-v1**, tabs **Overview / Inputs / Outputs / Template**.
After Steps 7 and 8 you'll see `lesson1-v2` (changes nothing) and `lesson1-v3` (modifies the SKU) appear in this list.

---

## Check yourself
1. Which component checks RBAC and Policy before a resource is created?
2. Why does the storage name use `uniqueString(resourceGroup().id)`?
3. What happens to other resources in the RG if you deploy in `Complete` mode?
4. Which command would you use to deploy a template that creates resource groups?
5. A lock named `CanNotDelete` has level `ReadOnly`. Can you change tags on the group? Can you delete it?
6. Why might an app fail to get storage account keys after a ReadOnly lock is added?
7. If you delete `lesson1-v1` from the deployment history, what happens to the storage account?

When you're done, tell me how each step went (paste any errors) and we'll move on to **Lesson 2: Bicep**.
