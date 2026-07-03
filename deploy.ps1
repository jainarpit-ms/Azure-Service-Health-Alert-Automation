<#
.SYNOPSIS
    Deploys the Azure Service Health Alert Automation ARM template.

.DESCRIPTION
    Creates (or reuses) a resource group and deploys ServiceHealthAlert.json,
    which provisions:
      - Office 365 API connection
      - Azure Blob Storage API connection
      - Consumption Logic App (AI agent-based alert router)
      - Action Group wired to the Logic App
      - Service Health Activity Log Alert

.PARAMETER SubscriptionId
    Target Azure subscription ID.

.PARAMETER ResourceGroupName
    Name of the resource group to deploy into (created if it does not exist).

.PARAMETER Location
    Azure region for the resource group and Logic App (e.g. "eastus").

.PARAMETER StorageAccountName
    Name of the existing Azure Storage account that holds the service owners CSV.

.PARAMETER StorageAccountKey
    Access key for the storage account. If omitted you must authorise the
    azureblob API connection manually in the Azure portal after deployment.

.PARAMETER CloudAdminEmail
    Email address (or distribution list) that receives failure notifications
    when alert routing fails or no service owner is found.
    e.g. "cloud-admins@contoso.com"

.PARAMETER ServiceOwnersBlobPath
    Relative path of the service owners CSV inside the storage account,
    e.g. "/demo/ServicesOwners.csv" (default).

.PARAMETER LogicAppName
    Override the default Logic App name.

.PARAMETER ActionGroupName
    Override the default Action Group name.

.PARAMETER AlertName
    Override the default Activity Log Alert name.

.PARAMETER DeploymentName
    ARM deployment name (defaults to a timestamped value).

.EXAMPLE
    .\deploy.ps1 `
        -SubscriptionId "00000000-0000-0000-0000-000000000000" `
        -ResourceGroupName "rg-service-health" `
        -Location "eastus" `
        -StorageAccountName "mystorageaccount" `
        -StorageAccountKey "base64key==" `
        -CloudAdminEmail "cloud-admins@contoso.com"
#>

[CmdletBinding()]
param (
    [Parameter(Mandatory = $true)]
    [string] $SubscriptionId,

    [Parameter(Mandatory = $true)]
    [string] $ResourceGroupName,

    [Parameter(Mandatory = $true)]
    [string] $Location,

    [Parameter(Mandatory = $true)]
    [string] $StorageAccountName,

    [Parameter(Mandatory = $false)]
    [string] $StorageAccountKey = "",

    [Parameter(Mandatory = $true)]
    [string] $CloudAdminEmail,

    [Parameter(Mandatory = $false)]
    [string] $ServiceOwnersBlobPath = "/demo/ServicesOwners.csv",

    [Parameter(Mandatory = $false)]
    [string] $LogicAppName = "la-service-health-handler-AIAgent",

    [Parameter(Mandatory = $false)]
    [string] $ActionGroupName = "ag-service-health",

    [Parameter(Mandatory = $false)]
    [string] $AlertName = "alert-service-health",

    [Parameter(Mandatory = $false)]
    [string] $DeploymentName = "ServiceHealthAlert-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

# ---------------------------------------------------------------------------
# 0. Resolve template path
# ---------------------------------------------------------------------------
$templateFile = Join-Path $PSScriptRoot "ServiceHealthAlert.json"
if (-not (Test-Path $templateFile)) {
    throw "ARM template not found at: $templateFile"
}

# ---------------------------------------------------------------------------
# 1. Authenticate / set subscription
# ---------------------------------------------------------------------------
Write-Host "`n[1/4] Setting active subscription to '$SubscriptionId'..." -ForegroundColor Cyan
az account set --subscription $SubscriptionId
if ($LASTEXITCODE -ne 0) { throw "Failed to set subscription. Run 'az login' first." }

# ---------------------------------------------------------------------------
# 2. Ensure resource group exists
# ---------------------------------------------------------------------------
Write-Host "`n[2/4] Ensuring resource group '$ResourceGroupName' exists in '$Location'..." -ForegroundColor Cyan
$rgExists = az group exists --name $ResourceGroupName | ConvertFrom-Json
if (-not $rgExists) {
    Write-Host "  Creating resource group '$ResourceGroupName'..."
    az group create --name $ResourceGroupName --location $Location | Out-Null
} else {
    Write-Host "  Resource group already exists — skipping creation."
}

# ---------------------------------------------------------------------------
# 3. Validate template (what-if)
# ---------------------------------------------------------------------------
Write-Host "`n[3/4] Running ARM what-if validation..." -ForegroundColor Cyan
$validateArgs = @(
    "deployment", "group", "what-if",
    "--name",                  $DeploymentName,
    "--resource-group",        $ResourceGroupName,
    "--template-file",         $templateFile,
    "--parameters",
        "location=$Location",
        "logicAppName=$LogicAppName",
        "actionGroupName=$ActionGroupName",
        "alertName=$AlertName",
        "azureBlobStorageAccountName=$StorageAccountName",
        "serviceOwnersBlobPath=$ServiceOwnersBlobPath",
        "cloudAdminEmail=$CloudAdminEmail"
)

if ($StorageAccountKey -ne "") {
    $validateArgs += "azureBlobStorageAccountKey=$StorageAccountKey"
}

az @validateArgs
if ($LASTEXITCODE -ne 0) {
    throw "What-if validation failed. Review the output above before proceeding."
}

# ---------------------------------------------------------------------------
# 4. Deploy
# ---------------------------------------------------------------------------
Write-Host "`n[4/4] Deploying '$DeploymentName' to resource group '$ResourceGroupName'..." -ForegroundColor Cyan
$deployArgs = @(
    "deployment", "group", "create",
    "--name",                  $DeploymentName,
    "--resource-group",        $ResourceGroupName,
    "--template-file",         $templateFile,
    "--parameters",
        "location=$Location",
        "logicAppName=$LogicAppName",
        "actionGroupName=$ActionGroupName",
        "alertName=$AlertName",
        "azureBlobStorageAccountName=$StorageAccountName",
        "serviceOwnersBlobPath=$ServiceOwnersBlobPath",
        "cloudAdminEmail=$CloudAdminEmail"
)

if ($StorageAccountKey -ne "") {
    $deployArgs += "azureBlobStorageAccountKey=$StorageAccountKey"
}

$result = az @deployArgs | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) {
    throw "Deployment failed. Check the Azure portal or run 'az deployment group show' for details."
}

# ---------------------------------------------------------------------------
# 5. Print outputs
# ---------------------------------------------------------------------------
Write-Host "`n--- Deployment Outputs ---" -ForegroundColor Green
$outputs = $result.properties.outputs
Write-Host "Logic App Resource ID    : $($outputs.logicAppResourceId.value)"
Write-Host "Logic App Trigger URL    : $($outputs.logicAppTriggerUrl.value)"
Write-Host "Action Group Resource ID : $($outputs.actionGroupResourceId.value)"
Write-Host "Activity Log Alert ID    : $($outputs.activityLogAlertResourceId.value)"

if ($StorageAccountKey -eq "") {
    Write-Host "`n[!] IMPORTANT: The Storage Account key was not provided." -ForegroundColor Yellow
    Write-Host "    Open the Azure portal -> API connections -> '$($result.properties.parameters.azureBlobConnectionName.value)'" -ForegroundColor Yellow
    Write-Host "    and authorise the connection manually before the Logic App can read the service owners CSV." -ForegroundColor Yellow
}

Write-Host "`nDeployment completed successfully.`n" -ForegroundColor Green
