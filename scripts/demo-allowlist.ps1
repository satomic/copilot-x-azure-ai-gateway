#Requires -Version 7.0
param(
    [string]$ResourceGroup,
    [string]$GatewayName
)
. "$PSScriptRoot\_common.ps1"
$ResourceGroup, $GatewayName = Resolve-DemoTarget $ResourceGroup $GatewayName
# Demo: Team Intern (Entra ID) holds the "AI Gateway Models User" role only on the gpt-4.1-mini alias
#       => requests to gpt-5.4 are rejected by the gateway (403); gpt-4.1-mini works.
# 演示：Team Intern（Entra ID）只在 gpt-4.1-mini 别名上拥有 “AI Gateway Models User” 角色
#       => 请求 gpt-5.4 被网关拒绝（403），gpt-4.1-mini 正常
$ctx = Get-GatewayContext $ResourceGroup $GatewayName
$token = Get-AzToken 'https://ai.gateway.azure.com'
$me = Get-TokenObjectId $token
# Built-in role definition ID of "AI Gateway Models User"
# 内置角色 “AI Gateway Models User” 的定义 ID
$modelsUserRole = 'a6b68e3d-a1f0-4c60-8678-237c050cf4ea'

# Step 1: show which aliases the current identity is granted on.
# 第 1 步：展示当前身份在哪些别名上有授权

Write-Host 'Team Intern gateway roles (granted per alias):' -ForegroundColor Cyan
foreach ($alias in Get-GatewayAliases $ctx) {
    $url = "https://management.azure.com$($alias.id)/providers/Microsoft.Authorization/roleAssignments?api-version=2022-04-01&`$filter=principalId eq '$me'"
    $hasRole = (Invoke-RestMethod $url -Headers $ctx.ArmHeaders).value | Where-Object { $_.properties.roleDefinitionId -like "*$modelsUserRole" }
    if ($hasRole) { Write-Host ("  √ {0,-13} AI Gateway Models User" -f $alias.properties.aliasName) -ForegroundColor Green }
    else { Write-Host ("  × {0,-13} (no role)" -f $alias.properties.aliasName) -ForegroundColor DarkGray }
}

# Step 2: call a disallowed model and an allowed model, and print the raw gateway responses.
# 第 2 步：分别调用未授权和已授权的模型，打印网关原始响应
foreach ($model in 'gpt-5.4', 'gpt-4.1-mini') {
    $body = @{ model = $model; messages = @(@{ role = 'user'; content = 'Say hi in 3 words' }) } | ConvertTo-Json -Depth 5
    $r = Invoke-WebRequest -Uri "$($ctx.BaseUrl)/chat/completions" -Method Post -ContentType 'application/json' -Body $body `
        -Headers @{ Authorization = "Bearer $token" } -SkipHttpErrorCheck
    if ($r.StatusCode -eq 200) {
        Write-Host ("Team Intern -> {0,-13} HTTP 200  {1}" -f $model, ($r.Content | ConvertFrom-Json).choices[0].message.content) -ForegroundColor Green
    } else {
        Write-Host ("Team Intern -> {0,-13} HTTP {1}  {2}" -f $model, $r.StatusCode, ($r.Content | ConvertFrom-Json).message) -ForegroundColor Red
    }
}
