#Requires -Version 7.0
param(
    [string]$ResourceGroup,
    [string]$GatewayName
)
. "$PSScriptRoot\_common.ps1"
$ResourceGroup, $GatewayName = Resolve-DemoTarget $ResourceGroup $GatewayName
# Azure AI Gateway smoke test: API key / Entra RBAC allowlist / no credential
# Azure AI Gateway 冒烟测试：API Key / Entra RBAC 白名单 / 无凭据
$hostName = az aigateway show -g $ResourceGroup -n $GatewayName --query properties.frontend.defaultHostname -o tsv
$baseUrl = "https://$hostName/default/models/openai/v1"
$alpha = (& "$PSScriptRoot\get-team-keys.ps1" -ResourceGroup $ResourceGroup -GatewayName $GatewayName | Where-Object Team -eq 'team-alpha').Key
$intern = az account get-access-token --resource https://ai.gateway.azure.com --query accessToken -o tsv

# Send one chat completion and return status code, estimated cost header and reply (or error message).
# 发送一次 chat completion，返回状态码、估算成本响应头以及回复（或错误信息）
function Invoke-Chat($Credential, $Model) {
    $body = @{ model = $Model; messages = @(@{ role = 'user'; content = 'Say hi in 3 words' }) } | ConvertTo-Json -Depth 5
    $headers = @{}
    if ($Credential) { $headers.Authorization = "Bearer $Credential" }
    $r = Invoke-WebRequest -Uri "$baseUrl/chat/completions" -Method Post -ContentType 'application/json' -Body $body -Headers $headers -SkipHttpErrorCheck
    $result = if ($r.StatusCode -eq 200) { ($r.Content | ConvertFrom-Json).choices[0].message.content } else { ($r.Content | ConvertFrom-Json).message }
    [pscustomobject]@{ Model = $Model; Status = $r.StatusCode; EstimatedCost = "$($r.Headers['x-cost-per-month-consumed'])"; Result = $result }
}

Write-Host "Gateway: $baseUrl" -ForegroundColor DarkGray
Write-Host '== 1. Team Alpha (API key) -> gpt-5.4 (expect 200)' -ForegroundColor Cyan
Invoke-Chat $alpha 'gpt-5.4' | Format-List
Write-Host '== 2. Team Intern (Entra ID) -> gpt-5.4 (expect 403: no role on this alias)' -ForegroundColor Cyan
Invoke-Chat $intern 'gpt-5.4' | Format-List
Write-Host '== 3. Team Intern (Entra ID) -> gpt-4.1-mini (expect 200)' -ForegroundColor Cyan
Invoke-Chat $intern 'gpt-4.1-mini' | Format-List
Write-Host '== 4. No credential (expect 401)' -ForegroundColor Cyan
Invoke-Chat $null 'gpt-5.4' | Format-List
