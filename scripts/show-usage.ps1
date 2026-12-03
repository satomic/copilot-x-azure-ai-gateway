#Requires -Version 7.0
param(
    [string]$ResourceGroup,
    [string]$GatewayName,
    [string]$Since = '24h',
    [string]$OutJson
)
. "$PSScriptRoot\_common.ps1"
$ResourceGroup, $GatewayName = Resolve-DemoTarget $ResourceGroup $GatewayName
# Summarize Copilot requests, governance events and estimated cost through Azure AI Gateway by team × model
# (data comes from the gateway's OpenTelemetry logs).
# API key callers show the key name; Entra callers are mapped to teams by Object ID.
# 按 团队 × 模型 汇总 Copilot 经 Azure AI Gateway 的请求、治理事件与估算成本（数据来自网关 OpenTelemetry 日志）
# API Key 调用方显示 Key 名称；Entra 调用方按 Object ID 映射到团队
$arm = @{ Authorization = "Bearer $(Get-AzToken 'https://management.azure.com')" }
$sub = az account show --query id -o tsv
$workspace = (Invoke-RestMethod "https://management.azure.com/subscriptions/$sub/resourceGroups/$ResourceGroup/providers/Microsoft.OperationalInsights/workspaces/$GatewayName-logs?api-version=2023-09-01" -Headers $arm).properties.customerId
$internOid = (Get-DemoSettings).InternObjectId
if (-not $internOid) { $internOid = Get-TokenObjectId (Get-AzToken 'https://ai.gateway.azure.com') }
$teamsByOid = @{ $internOid = 'team-intern' }
$oidCase = ($teamsByOid.GetEnumerator() | ForEach-Object { "oid == '$($_.Key)', '$($_.Value)'" }) -join ', '

# KQL: keep only model calls, resolve the team, then aggregate status codes and estimated cost by team × model.
# KQL：只保留模型调用，解析团队，再按 团队 × 模型 汇总状态码和估算成本
$query = @"
OTelLogs
| where TimeGenerated > ago($Since)
| extend a = todynamic(Attributes)
| where isnotempty(tostring(a['gen_ai.request.model']))
| extend keyId = tostring(a['azure.ai_gateway.api_key_id']), oid = tostring(a['azure.ai_gateway.identity.claims.oid'])
| extend Team = case(isnotempty(keyId), keyId, isempty(oid), '(unauthenticated)', $oidCase, strcat('entra:', oid))
| extend Model = tostring(a['gen_ai.request.model']), Status = tostring(a['http.response.status_code'])
| summarize Requests = count(), Ok = countif(Status == '200'), Denied403 = countif(Status == '403'), Throttled429 = countif(Status == '429'),
            EstCostUsd = round(sum(todouble(a['azure.ai_gateway.client.token.cost'])), 4) by Team, Model
| order by Team asc, Model asc
"@
# Call the Log Analytics query API directly (much faster than az monitor log-analytics query)
# 直接调用 Log Analytics 查询 API（比 az monitor log-analytics query 快得多）
$la = @{ Authorization = "Bearer $(Get-AzToken 'https://api.loganalytics.io')" }
$result = Invoke-RestMethod "https://api.loganalytics.io/v1/workspaces/$workspace/query" -Method Post -Headers $la `
    -ContentType 'application/json' -Body (@{ query = $query } | ConvertTo-Json)
# Convert the column/row result into PowerShell objects.
# 把列 / 行格式的结果转换为 PowerShell 对象
$table = $result.tables[0]
$rows = foreach ($r in $table.rows) {
    $o = [ordered]@{}
    for ($i = 0; $i -lt $table.columns.Count; $i++) { $o[$table.columns[$i].name] = $r[$i] }
    [pscustomobject]$o
}
$rows | Select-Object Team, Model, Requests, Ok, Denied403, Throttled429, @{ n = 'EstCostUsd'; e = { '{0:N4}' -f [double]$_.EstCostUsd } } | Format-Table -AutoSize
if ($OutJson) { $rows | ConvertTo-Json -Depth 4 | Set-Content $OutJson -Encoding utf8 }
