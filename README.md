# Tenant configuration drift

Create a Microsoft Graph Tenant Configuration Management (TCM) snapshot, review it as a baseline, and create a **monitor-only** monitor. An Azure DevOps pipeline checks the monitor and reports active drift every day. TCM itself evaluates the baseline every six hours; the pipeline reads existing results and does not trigger a new evaluation or remediate settings.

## Prerequisites

- A supported tenant in the global cloud, PowerShell 7, and Azure CLI. Check the [TCM overview and supported resources](https://learn.microsoft.com/en-us/graph/unified-tenant-configuration-management-concept-overview) and your tenant's licensing and quotas.
- Set up the **Tenant Configuration Management service principal** and its workload-specific permissions, including any Exchange, Defender, or Purview permissions for the selected resources. These are separate from the Graph permissions of the calling identity. Follow [Microsoft's authentication setup](https://learn.microsoft.com/en-us/graph/utcm-authentication-setup).
- The identity creating snapshots and monitors needs the Microsoft Graph `ConfigurationMonitoring.ReadWrite.All` application permission with admin consent. For a local delegated Azure CLI sign-in, grant the corresponding delegated permission and required administrator role. The pipeline identity only needs the Graph application permission `ConfigurationMonitoring.Read.All` with admin consent. Assign permissions to the actual service principal used by the Azure DevOps service connection.
- Create an Azure Resource Manager service connection using workload identity federation; authorize only this pipeline. Azure CLI must be able to get a Graph token in the intended tenant. No client secret is needed in the pipeline.

## Capture and approve a baseline

Sign in to the intended tenant, select an Azure subscription in that tenant, and choose [supported resource types](https://learn.microsoft.com/en-us/graph/unified-tenant-configuration-management-concept-overview). This example selects Entra conditional access policies; ensure the TCM service principal has the documented workload permissions first.

```powershell
az login --tenant <tenant-id>
az account set --subscription <subscription-id>
New-Item -ItemType Directory -Force snapshots | Out-Null
./scripts/New-TcmSnapshot.ps1 -ResourceType 'microsoft.entra.conditionalAccessPolicy' -OutputPath ./snapshots/baseline.json
```

The script waits for the asynchronous snapshot job and refuses partial or failed snapshots and existing output files. Review the captured instances and properties, remove unwanted or volatile settings, and approve the baseline **before** creating a monitor. A snapshot represents actual settings, not necessarily a secure or desired configuration. Snapshot jobs expire; preserve the reviewed baseline in an appropriately access-controlled, versioned location. The ignored `snapshots/` folder is local only. Baselines can contain sensitive tenant configuration: do not commit them to a public or broadly accessible repository.

```powershell
./scripts/New-TcmMonitor.ps1 -BaselinePath ./snapshots/baseline.json -DisplayName 'Production baseline'
```

Save the returned monitor ID. Creating a monitor is an explicit operation and repeated invocations create additional monitors. It monitors the specific instances and properties in the reviewed baseline, not automatically every future instance of a resource type. Updating a monitor baseline deletes its previous results and drift records; archive required evidence first.

## Daily pipeline

Create an Azure DevOps YAML pipeline pointing at `azure-pipelines.yml`. Set pipeline variables `azureServiceConnection` to the authorized service connection name and `tcmMonitorId` to the monitor ID. The YAML schedule targets `main` at 07:00 UTC daily, including when there are no code changes; adjust the branch and time as needed. Remove any UI-defined schedules, which override YAML schedules, then enable and run the pipeline.

The pipeline fails for active drift, an inactive monitor, a failed or partial latest run, missing results, or a successful result older than 24 hours. A new monitor may take up to six hours to run, so an initial check can fail until results are available. Configure Azure DevOps failure notifications for the relevant team. On a completed healthy check, a `tcm-drift-report` pipeline artifact contains the latest result and active drift details, including current and desired values. Restrict pipeline, log, and artifact access and configure retention appropriately. A health or API failure can occur before a report is generated; inspect the pipeline error and the monitor in Graph.

To run a check locally after authenticating with an identity having Graph read permission:

```powershell
./scripts/Test-TcmDrift.ps1 -MonitorId '<monitor-id>' -ReportPath ./snapshots/drift-report.json
```

For offline tests with Pester 5 installed, run `Invoke-Pester ./tests/Tcm.Tests.ps1`. The tests mock Graph and do not require a tenant.

## Operational considerations

- Graph currently documents 30 monitors and 800 monitored resource evaluations per tenant per day. Four runs per day consume four evaluations per baseline instance. Snapshot limits include 20,000 extracted resources per month, 12 visible jobs, and seven-day retention. Check [current limits](https://learn.microsoft.com/en-us/graph/api/resources/unified-tenant-configuration-management-api-overview?view=graph-rest-1.0), licensing, and permissions before scaling.
- Six-hour sampling can miss changes that are made and reversed between runs. Monitoring a baseline does not discover all newly created instances; use audit logs and complementary controls as needed.
- Review [Microsoft's snapshot guidance](https://learn.microsoft.com/en-us/entra/id-governance/tenant-governance/how-to-create-snapshots), [Graph throttling guidance](https://learn.microsoft.com/en-us/graph/throttling), and this [community walkthrough](https://michev.info/blog/post/7534/meet-the-supported-version-of-microsoft-365-dsc-utcm-quick-look-part-2). API errors, including throttling, fail the pipeline rather than being treated as a clean result; rerun after resolving the error.