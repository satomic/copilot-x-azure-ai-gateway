#Requires -Version 7.0
param(
    [string]$ResourceGroup,
    [string]$GatewayName,
    [int]$Requests = 5
)
. "$PSScriptRoot\_common.ps1"
$ResourceGroup, $GatewayName = Resolve-DemoTarget $ResourceGroup $GatewayName
# Demo: Team Intern (Entra ID identity) has a 5,000 TPM token limit on the gpt-4.1-mini alias;
# after consecutive requests Azure AI Gateway returns 429 + Retry-After.
# 演示：Team Intern（Entra ID 身份）在 gpt-4.1-mini 别名上的 Token 限额为 5,000 TPM，
# 连续请求后 Azure AI Gateway 返回 429 + Retry-After
$hostName = az aigateway show -g $ResourceGroup -n $GatewayName --query properties.frontend.defaultHostname -o tsv
$baseUrl = "https://$hostName/default/models/openai/v1"
$intern = az account get-access-token --resource https://ai.gateway.azure.com --query accessToken -o tsv
# A deliberately long prompt (about 2,000+ tokens) so a few requests exhaust the per-minute budget.
# 故意构造的长提示词（约 2,000 多个 Token），几次请求即可耗尽每分钟额度
$prompt = ('Explain this code: ' + ('def calculate_total(items): return sum(i["price"]*i["qty"] for i in items)' * 120))

foreach ($n in 1..$Requests) {
    $body = @{ model = 'gpt-4.1-mini'; max_tokens = 50; messages = @(@{ role = 'user'; content = $prompt }) } | ConvertTo-Json -Depth 5
    $r = Invoke-WebRequest -Uri "$baseUrl/chat/completions" -Method Post -ContentType 'application/json' -Body $body `
        -Headers @{ Authorization = "Bearer $intern" } -SkipHttpErrorCheck
    if ($r.StatusCode -eq 200) {
        $u = ($r.Content | ConvertFrom-Json).usage
        Write-Host ("[{0}] team-intern -> HTTP 200  tokens={1}  est.cost=`${2}" -f $n, $u.total_tokens, "$($r.Headers['x-cost-per-month-consumed'])") -ForegroundColor Green
    } else {
        Write-Host ("[{0}] team-intern -> HTTP {1}  Retry-After={2}s  {3}" -f $n, $r.StatusCode, "$($r.Headers['Retry-After'])", ($r.Content | ConvertFrom-Json).message) -ForegroundColor Red
    }
}
