{/* Components used: Callout. Provide it through your MDX provider, or replace it with blockquotes. */}

# CI/CD AZURE DEVOPS PIPELINES WITH IAC (ANSIBLE TOWER)

Provision Azure infrastructure from a single Azure DevOps pipeline run. The pipeline picks the right environment settings, launches **Ansible Tower building blocks** for each requested resource, and tags everything it creates.

<Callout type="info">
  Pick an environment, tick the resources you need, and run. The pipeline does the rest.
</Callout>

## Introduction

This repository contains an Azure DevOps YAML pipeline and a set of PowerShell scripts that automate Azure resource creation:

- A **parameterized entry pipeline** (`build-infra.yml`) selects variables, secrets and the service connection for the chosen environment.
- A **deployment template** (`deploy-infra.yml`) decides which resources to create and in what order.
- A **reusable step template** (`launch-bb.yml`) builds the building block parameters and launches the job in Ansible Tower.
- **PowerShell scripts** call the naming API, the IPAM API, Ansible Tower and Azure to do the work.

## Key features

| Feature | Description |
| --- | --- |
| Multi-environment | Dev, Staging, UAT and Production variable files |
| Optional resources | Each resource is toggled with a pipeline parameter |
| IPAM integration | Reserves routable IP ranges for virtual networks and subnets |
| Building blocks | Launches Ansible Tower job templates and waits for completion |
| Automatic tagging | Applies the `Feature_Team` tag to created resources |
| Name capture | Extracts the created resource name and ID from Tower output |

### Resources the pipeline can deploy

- Logic App
- Storage Account and File Share
- Service Bus
- Virtual Network (IPAM routable) and two subnets (Application Gateway and KaaS)
- Application Gateway (WAF v2)
- Network Security Group
- SQL Server and SQL Database

## Architecture

```mermaid
sequenceDiagram
    autonumber
    actor U as User
    participant B as build-infra.yml
    participant V as variables/infra-ENV.yml
    participant D as deploy-infra.yml
    participant T as variables/infra-bb-template-id.yml
    participant L as templates/launch-bb.yml
    participant GN as Generate-Name.ps1
    participant GI as Generate-Ipam-range.ps1
    participant GP as Generate-BB-Params.ps1
    participant DB as Deploy-BB.ps1
    participant AT as Apply-Tags.ps1
    participant EXT as APIs / Ansible Tower / Azure

    U->>B: Run pipeline (environment + parameters)
    B->>V: Select infra-dev/stg/uat/prod
    B->>B: Select variable group and service connection
    B->>D: Template call with parameters
    D->>T: Load building block template IDs
    D->>GN: Generate IP range name
    GN->>EXT: Naming API
    D->>GI: Create IP range
    GI->>EXT: IPAM API

    loop For each enabled resource
        D->>L: Template call (bbName, templateId, inputs)
        L->>GP: Build parameters JSON
        GP-->>L: Pipeline variable "params"
        L->>DB: Launch building block
        DB->>EXT: Launch Ansible Tower job and wait
        EXT-->>DB: Final status and stdout
        DB-->>D: Output resource name / id
        D->>AT: Apply Feature_Team tag
        AT->>EXT: Azure (Update-AzTag)
    end

    D-->>U: Infrastructure deployed
```

Architectural view of the CI/CD Pipeline disposition (Sequence UML Diagram).

<img width="1617" height="648" alt="image" src="https://github.com/user-attachments/assets/57318015-0949-464c-a99b-1869c2973b0c" />

A PDF version is available in [pipeline-sequence-diagram.pdf](./pipeline-sequence-diagram.pdf).

## Project structure

```text
iac/
├── pipelines/
│   ├── build-infra.yml          # Entry pipeline (parameters, environment selection)
│   ├── deploy-infra.yml         # Provisioning job (resource order and conditions)
│   ├── templates/
│   │   └── launch-bb.yml        # Reusable steps: build params, launch building block
│   └── variables/
│       ├── infra-dev.yml        # Development / QA / POC values
│       ├── infra-stg.yml        # Staging values
│       ├── infra-uat.yml        # UAT values
│       ├── infra-prod.yml       # Production values
│       └── infra-bb-template-id.yml  # Ansible Tower job template IDs
└── scripts/
    ├── Generate-BB-Params.ps1   # Builds the JSON passed to the building block
    ├── Deploy-BB.ps1            # Launches the Tower job and captures the output
    ├── Generate-Name.ps1        # Calls the naming API
    ├── Generate-Ipam-range.ps1  # Reserves an IP range through IPAM
    └── Apply-Tags.ps1           # Applies the Feature_Team tag
```

| Path | Purpose |
| --- | --- |
| `pipelines/build-infra.yml` | Defines the run-time parameters and maps the environment to variables, secrets and the service connection |
| `pipelines/deploy-infra.yml` | Runs the `Provisioning` deployment job and calls each building block |
| `pipelines/templates/launch-bb.yml` | Wraps `Generate-BB-Params.ps1` and `Deploy-BB.ps1` for every resource |
| `pipelines/variables/` | Per-environment values plus the Tower template IDs |
| `scripts/` | PowerShell helpers used by the pipeline |

## Tech stack

| Tool | Purpose | Where |
| --- | --- | --- |
| Azure DevOps Pipelines (YAML) | Orchestration | `pipelines/` |
| Ansible Tower / AAP | Runs the building blocks | `scripts/Deploy-BB.ps1` |
| PowerShell 7 | Helper scripts | `scripts/` |
| Azure PowerShell and Azure CLI | Tagging and storage file share | `deploy-infra.yml` |
| IPAM and naming APIs | IP range and resource names | `scripts/Generate-*.ps1` |
 
## Prerequisites
 
- An Azure DevOps project with permission to run the pipeline
- Service connections named for non-production and production
- Variable groups for non-production and production secrets
- An Azure DevOps environment named `Infrastructure`
- Network access from the build agent to Ansible Tower, the IPAM API and the naming API
- An agent pool matching the one set in `build-infra.yml`
 
## Setup
 
1. Clone the repository into Azure DevOps (or import it).
2. Create the service connections and variable groups referenced in `build-infra.yml`.
3. Add the required secrets to the variable groups (see the table below).
4. Create a pipeline from `pipelines/build-infra.yml`.
5. Confirm the Tower job template IDs in `pipelines/variables/infra-bb-template-id.yml`.

<Callout type="warning">
  Never commit secrets. Keep `var-atSecret` and `var-spnSecret` in the variable groups only.
</Callout>

## Configuration

### Environment selection

| Environment | Variables file | Secrets group | Service connection |
| --- | --- | --- | --- |
| Development / QA / POC | `infra-dev.yml` | `Secrets-NON-PROD` | `NON-PROD` |
| Staging | `infra-stg.yml` | `Secrets-PROD` | `PROD` |
| UAT | `infra-uat.yml` | `Secrets-PROD` | `PROD` |
| Production | `infra-prod.yml` | `Secrets-PROD` | `PROD` |

<Callout type="info">
  The environment parameter currently lists only `Development`, `QA`, `UAT` and `Production`. Add `Staging` and `POC` to the `values` list if you want to select them from the UI.
</Callout>
 
### Variables and secrets
 
| Name | Where it is set | Used by |
| --- | --- | --- |
| `var_atUser` | Variables file, value taken from `var-atUser` | `Deploy-BB.ps1` (Tower user) |
| `var-atSecret` | Variable group | `Deploy-BB.ps1` (Tower secret) |
| `var_credentials` | Variables file | Tower credentials list |
| `var_spnId` | Variables file | Naming and IPAM scripts |
| `var-spnSecret` | Variable group | Naming and IPAM scripts |
| `var_ipamUrl`, `var_ipamOrganization` | Variables file | IPAM |
| `var_vnetRequiredIps`, `var_subnetRequiredIps` | Variables file | IP range sizing |
| `var_keyVaultName`, `var_wafBackendAddress` | Variables file | SQL Server and Application Gateway |

## Usage

Run the pipeline from Azure DevOps and set the parameters, for example:
 
```yaml
environment: Development
location: eastus
resourceGroupName: my-team-rg
storageAccount: true
serviceBus: true
virtualNetwork: false
```

<details>
<summary>All pipeline parameters</summary>

| Parameter | Description |
| --- | --- |
| `environment` | Target environment |
| `location` | Azure region |
| `resourceGroupName` | Resource group to use |
| `logicApp` | Deploy a Logic App |
| `storageAccount` | Deploy Storage Account and File Share |
| `serviceBus` | Deploy Service Bus |
| `virtualNetwork` | Deploy a routable virtual network (IPAM) |
| `ipamLocation`, `ipRangeRegion` | IPAM location and region |
| `virtualNetworkName` | Existing virtual network name |
| `subnet`, `subnetName` | Application Gateway subnet |
| `subnet2`, `subnet2Name` | KaaS subnet |
| `deployAppGateway`, `appGatewayName` | Application Gateway |
| `deployNsg` | Network Security Group |
| `sqlServer`, `sqlServerName`, `keyVaultName`, `sqlSubnetName` | SQL Server |
| `sqlDB` | SQL Database |

</details>

### Run a script locally
 
```powershell

./scripts/Apply-Tags.ps1 -feature_team 'MyTeam' -ResourceGroupName 'my-team-rg' -ResourceName 'N/A'
```

## Troubleshooting
 
<details>
<summary>The pipeline cannot find a variables file</summary>
Check that the paths in `build-infra.yml` and `deploy-infra.yml` point to `/pipelines/variables/`.
</details>
<details>
<summary>The Tower job ends as failed</summary>
Open the job URL printed by `Deploy-BB.ps1` and review the Tower output. Then check the template ID and the credentials list.
</details>
<details>
<summary>The resource name is empty after deployment</summary>
`Deploy-BB.ps1` reads the resource ID from the Tower output and matches it with the `bbName`. Check the building block name against the mapping in the script.
</details>
## Contributing

1. Create a feature branch from the main branch.
2. Keep each environment file in sync when you add a variable.
3. Use the same alphabetical ordering for variable keys.
4. Open a pull request and request a review.
5. Do not add secrets or tenant-specific values that should live in variable groups.
