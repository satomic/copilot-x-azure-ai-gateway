#Requires -Version 7.0
param(
    [string]$ResourceGroup,
    [string]$GatewayName
)
. "$PSScriptRoot\_common.ps1"
$ResourceGroup, $GatewayName = Resolve-DemoTarget $ResourceGroup $GatewayName
# Connect Azure AI Gateway OpenTelemetry metrics / logs / traces to Application Insights
# (equivalent to the AI Gateway portal Monitoring › Configure wizard, see official Lab 13).
# Prerequisite: infra/main.bicep is deployed (it creates Application Insights with OTLP ingestion enabled).
# 把 Azure AI Gateway 的 OpenTelemetry 指标 / 日志 / 追踪接入 Application Insights
# （与 AI Gateway 门户 Monitoring › Configure 向导等效，参考官方 Lab 13）
# 前提：infra/main.bicep 已部署（创建了开启 OTLP 接入的 Application Insights）
$ErrorActionPreference = 'Stop'
$component = "$GatewayName-insights"

$componentId = az resource show -g $ResourceGroup -n $component --resource-type Microsoft.Insights/components --query id -o tsv
if (-not $componentId) { throw "Application Insights '$component' not found; deploy infra/main.bicep first." }
# Wait until the OTLP endpoints and the data collection rule (DCR) are provisioned.
# 等待 OTLP 端点和数据收集规则（DCR）生成
$ready = "(properties.OTLPMetricsEndpoint && properties.OTLPLogsEndpoint && properties.OTLPTracesEndpoint) && properties.DataCollectionRuleResourceId || ''"
while (-not (az resource show --ids $componentId --api-version 2020-02-02 --query $ready -o tsv)) {
    Write-Host 'Waiting for OTLP endpoints...'; Start-Sleep -Seconds 15
}
function Get-Otlp($name) { az resource show --ids $componentId --api-version 2020-02-02 --query "properties.$name" -o tsv }
$dcr = Get-Otlp DataCollectionRuleResourceId
$metrics = Get-Otlp OTLPMetricsEndpoint
$logs = Get-Otlp OTLPLogsEndpoint
$traces = Get-Otlp OTLPTracesEndpoint

# The gateway managed identity needs Monitoring Metrics Publisher on the DCR to publish telemetry.
# 网关托管身份需要 DCR 上的 Monitoring Metrics Publisher 才能发布遥测
$principal = az aigateway show -g $ResourceGroup -n $GatewayName --query identity.principalId -o tsv
$existing = az role assignment list --assignee $principal --scope $dcr --role 'Monitoring Metrics Publisher' --query '[0].id' -o tsv
if (-not $existing) {
    az role assignment create --assignee-object-id $principal --assignee-principal-type ServicePrincipal `
        --role 'Monitoring Metrics Publisher' --scope $dcr -o none
}

# Exporter config: send telemetry with managed identity, and attach caller claims (tid / oid / appid / azp)
# as attributes so usage can be attributed per team.
# 导出器配置：用托管身份发送遥测，并把调用方声明（tid / oid / appid / azp）作为属性附加，便于按团队归因
$otel = "{metricsEndpoint:'$metrics',logsEndpoint:'$logs',tracesEndpoint:'$traces',credentials:{managedIdentity:{resource:'https://monitor.azure.com'}}}"
$claims = '{attributes:[{source:{kind:claims,value:tid},signals:[logs,traces,metrics]},{source:{kind:claims,value:oid},signals:[logs,traces,metrics]},{source:{kind:claims,value:appid},signals:[logs,traces]},{source:{kind:claims,value:azp},signals:[logs,traces]}]}'
$verb = if (az aigateway telemetry-exporter list -g $ResourceGroup --gateway-name $GatewayName --query "[?name=='appinsights'].name" -o tsv) { 'update' } else { 'create' }

# Role assignments take time to propagate; retry on failure.
# 角色分配需要时间传播，失败时重试
foreach ($attempt in 1..10) {
    $out = if ($verb -eq 'create') {
        az aigateway telemetry-exporter create -g $ResourceGroup --gateway-name $GatewayName -n appinsights `
            --kind OpenTelemetry --payload-capture false --open-telemetry $otel --telemetry $claims -o none 2>&1
    } else {
        az aigateway telemetry-exporter update -g $ResourceGroup --gateway-name $GatewayName -n appinsights `
            --open-telemetry $otel --telemetry $claims -o none 2>&1
    }
    if ($LASTEXITCODE -eq 0) { Write-Host "Telemetry exporter 'appinsights' ${verb}d -> $component" -ForegroundColor Green; return }
    Write-Host "Attempt ${attempt}: $out"; Start-Sleep -Seconds 30
}
throw 'Failed to configure telemetry exporter.'
