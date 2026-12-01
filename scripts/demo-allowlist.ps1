#Requires -Version 7.0
param(
    [string]$ResourceGroup,
    [string]$GatewayName
)
. "$PSScriptRoot\_common.ps1"
$ResourceGroup, $GatewayName = Resolve-DemoTarget $ResourceGroup $GatewayName
# 演示：Team Intern（Entra ID）只在 gpt-4.1-mini 别名上拥有 “AI Gateway Models User” 角色
#       => 请求 gpt-5.4 被网关拒绝（403），gpt-4.1-mini 正常
$ctx = Get-GatewayContext $ResourceGroup $GatewayName
$token = Get-AzToken 'https://ai.gateway.azure.com'
$me = Get-TokenObjectId $token
$modelsUserRole = 'a6b68e3d-a1f0-4c60-8678-237c050cf4ea'

Write-Host "Team Intern 的网关角色（按别名授予）：" -ForegroundColor Cyan
foreach ($alias in Get-GatewayAliases $ctx) {
    $url = "https://management.azure.com$($alias.id)/providers/Microsoft.Authorization/roleAssignments?api-version=2022-04-01&`$filter=principalId eq '$me'"
    $hasRole = (Invoke-RestMethod $url -Headers $ctx.ArmHeaders).value | Where-Object { $_.properties.roleDefinitionId -like "*$modelsUserRole" }
    if ($hasRole) { Write-Host ("  √ {0,-13} AI Gateway Models User" -f $alias.properties.aliasName) -ForegroundColor Green }
    else { Write-Host ("  × {0,-13} (no role)" -f $alias.properties.aliasName) -ForegroundColor DarkGray }
}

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
