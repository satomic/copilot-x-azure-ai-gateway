#Requires -Version 7.0
param(
    [Parameter(Mandatory)][string]$ResourceGroup,
    [string]$DeploymentName = 'aigw-copilot-standalone'
)
# Post-deployment steps for main.bicep (these two cannot be declared in an ARM template):
#   1. Workspace-level monthly cost limit (the default workspace does not support PUT; only az aigateway policy can set it)
#   2. Connect gateway telemetry to Application Insights (waits for OTLP endpoints and grants the DCR role)
# main.bicep 部署后的配置步骤（这两项无法用 ARM 模板声明）：
#   1. 工作区级月度成本上限（默认工作区不支持 PUT，只能用 az aigateway policy 设置）
#   2. 把网关遥测接入 Application Insights（需等待 OTLP 端点生成并授予 DCR 角色）
$ErrorActionPreference = 'Stop'
$state = az deployment group show -g $ResourceGroup -n $DeploymentName --query properties.provisioningState -o tsv
if ($state -ne 'Succeeded') { throw "Deployment '$DeploymentName' state is '$state'; deploy infra/main.bicep successfully first." }
$out = az deployment group show -g $ResourceGroup -n $DeploymentName --query properties.outputs -o json | ConvertFrom-Json
$gateway = $out.gatewayName.value

# Per-team budget overrides (API key or Entra claims) come from the Bicep output costLimitOverrides.
# 各团队的预算覆盖（API Key 或 Entra 声明）来自 Bicep 输出 costLimitOverrides
$overridesFile = New-TemporaryFile
$out.costLimitOverrides.value | ConvertTo-Json -Depth 5 -AsArray | Set-Content $overridesFile -Encoding utf8NoBOM
az aigateway policy set-cost-limit -g $ResourceGroup --gateway-name $gateway --id team-monthly-budget `
    --amount $out.defaultMonthlyBudgetUsd.value --period month --counter-key Identity --overrides "@$overridesFile" -o none
if ($LASTEXITCODE -ne 0) { throw 'Failed to set workspace cost limit.' }
Remove-Item $overridesFile
Write-Host "Workspace cost limit set: default `$$($out.defaultMonthlyBudgetUsd.value)/month, $($out.costLimitOverrides.value.Count) team override(s)" -ForegroundColor Green

& "$PSScriptRoot\connect-telemetry.ps1" -ResourceGroup $ResourceGroup -GatewayName $gateway
