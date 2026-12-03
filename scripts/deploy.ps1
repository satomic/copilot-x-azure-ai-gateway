#Requires -Version 7.0
<#
.SYNOPSIS
  One-click demo deployment: Azure AI Gateway + team credentials + per-model authorization + token limits + cost limits + telemetry.
  一键部署 Demo：Azure AI Gateway + 团队凭据 + 按模型授权 + Token 限额 + 成本上限 + 遥测。
.EXAMPLE
  .\scripts\deploy.ps1 -ResourceGroup rg-aigw-copilot-demo -FoundryAccountName my-foundry
.EXAMPLE
  .\scripts\deploy.ps1 -ResourceGroup rg-aigw-copilot-demo -FoundryAccountName my-foundry -ValidateOnly
#>
param(
    [Parameter(Mandatory)][string]$ResourceGroup,
    [Parameter(Mandatory)][string]$FoundryAccountName,
    [string]$GatewayName = 'aigw-copilot-demo',
    # Entra user Object ID used by Team Intern; defaults to the signed-in user.
    # Team Intern 使用的 Entra 用户 Object ID，默认是当前登录用户
    [string]$InternObjectId,
    [string]$DeploymentName = 'aigw-copilot-standalone',
    [switch]$ValidateOnly
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\_common.ps1"

# 1. Environment checks: az extension, resource providers, Foundry account and model deployments
# 1. 环境检查
if (-not (az extension show -n aigateway --query name -o tsv 2>$null)) {
    Write-Host 'Installing az extension: aigateway' -ForegroundColor Cyan
    az extension add -n aigateway -o none
}
foreach ($ns in 'Microsoft.ApiManagement', 'Microsoft.Insights', 'Microsoft.OperationalInsights', 'Microsoft.Monitor') {
    if ((az provider show -n $ns --query registrationState -o tsv) -ne 'Registered') {
        Write-Host "Registering resource provider $ns" -ForegroundColor Cyan
        az provider register -n $ns --wait -o none
    }
}
if (-not (az cognitiveservices account show -g $ResourceGroup -n $FoundryAccountName --query id -o tsv 2>$null)) {
    throw "Foundry account '$FoundryAccountName' not found in resource group '$ResourceGroup'."
}
$deployments = az cognitiveservices account deployment list -g $ResourceGroup -n $FoundryAccountName --query '[].name' -o tsv
$missing = 'gpt-5.4', 'gpt-4.1-mini', 'gpt-6-luna' | Where-Object { $_ -notin $deployments }
if ($missing) {
    Write-Warning "Foundry deployments not found: $($missing -join ', '). Create them, or edit the 'models' param in infra/main.bicep."
}
if (-not $InternObjectId) { $InternObjectId = az ad signed-in-user show --query id -o tsv }

# 2. Deploy Bicep (parameters are passed to main.bicepparam via environment variables)
# 2. 部署 Bicep（参数通过环境变量传给 main.bicepparam）
$env:AIGW_GATEWAY_NAME = $GatewayName
$env:AIGW_FOUNDRY_ACCOUNT = $FoundryAccountName
$env:AIGW_INTERN_OBJECT_ID = $InternObjectId
$bicep = Join-Path $PSScriptRoot '..\infra\main.bicep'
$params = Join-Path $PSScriptRoot '..\infra\main.bicepparam'
if ($ValidateOnly) {
    az deployment group validate -g $ResourceGroup -f $bicep -p $params --query properties.provisioningState -o tsv
    if ($LASTEXITCODE -ne 0) { throw 'Validation failed.' }
    Write-Host 'Validation passed. No resources were created.' -ForegroundColor Green
    return
}
Write-Host "Deploying $GatewayName to $ResourceGroup (about 3 to 5 minutes)..." -ForegroundColor Cyan
az deployment group create -g $ResourceGroup -n $DeploymentName -f $bicep -p $params -o none
if ($LASTEXITCODE -ne 0) { throw 'Bicep deployment failed.' }

# 3. Remember the deployment target so the other scripts need no parameters
# 3. 记住部署目标，其余脚本无需再传参数
New-Item -ItemType Directory -Force (Split-Path $script:SettingsPath) | Out-Null
[ordered]@{ ResourceGroup = $ResourceGroup; GatewayName = $GatewayName; InternObjectId = $InternObjectId } |
    ConvertTo-Json | Set-Content $script:SettingsPath -Encoding utf8NoBOM
Write-Host "Settings saved: $script:SettingsPath" -ForegroundColor Green

# 4. Settings ARM cannot declare: workspace cost limit + telemetry
# 4. ARM 无法声明的配置：工作区成本上限 + 遥测
& "$PSScriptRoot\post-deploy.ps1" -ResourceGroup $ResourceGroup -DeploymentName $DeploymentName
Write-Host 'Done. Next: .\scripts\test-gateway.ps1' -ForegroundColor Green
