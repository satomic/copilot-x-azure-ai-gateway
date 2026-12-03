#Requires -Version 7.0
param(
    [string]$ResourceGroup,
    [string]$GatewayName,
    [string]$OutDir = "$HOME\.copilot-aigw-demo"
)
. "$PSScriptRoot\_common.ps1"
$ResourceGroup, $GatewayName = Resolve-DemoTarget $ResourceGroup $GatewayName
# Generate a BYOK providers.json for Copilot CLI pointing at Azure AI Gateway (standalone service):
#   aigw-alpha  : Team Alpha's gateway API key (a runtime key valid for the whole workspace)
#   aigw-intern : Team Intern's Entra ID identity (holds AI Gateway Models User only on the gpt-4.1-mini alias)
# The file contains plaintext credentials, so it is written to the user profile, not the repo.
# The Entra token expires in about 1 hour; re-run this script before the demo.
# 为 Copilot CLI 生成 BYOK providers.json，指向 Azure AI Gateway（独立服务）：
#   aigw-alpha  : Team Alpha 的网关 API Key（网关对整个工作区生效的运行时密钥）
#   aigw-intern : Team Intern 的 Entra ID 身份（仅在 gpt-4.1-mini 别名上拥有 AI Gateway Models User 角色）
# 文件包含明文凭据，写到用户目录而非代码仓库。Entra Token 约 1 小时过期，演示前重新运行本脚本。
$ErrorActionPreference = 'Stop'
$hostName = az aigateway show -g $ResourceGroup -n $GatewayName --query properties.frontend.defaultHostname -o tsv
$baseUrl = "https://$hostName/default/models/openai/v1"
$alphaKey = (& "$PSScriptRoot\get-team-keys.ps1" -ResourceGroup $ResourceGroup -GatewayName $GatewayName | Where-Object Team -eq 'team-alpha').Key
$internToken = az account get-access-token --resource https://ai.gateway.azure.com --query accessToken -o tsv

# GPT-5.x models use the Responses API (wireApi: responses). The gateway has no GET /models, so models are listed explicitly.
# GPT-5.x 使用 Responses API（wireApi: responses）。网关没有 GET /models，因此需手动列出模型
$config = [ordered]@{
    providers = @(
        [ordered]@{ name = 'aigw-alpha'; type = 'openai'; baseUrl = $baseUrl; wireApi = 'responses'; apiKey = $alphaKey },
        [ordered]@{ name = 'aigw-intern'; type = 'openai'; baseUrl = $baseUrl; bearerToken = $internToken }
    )
    models    = @(
        [ordered]@{ id = 'gpt-5.4'; provider = 'aigw-alpha'; name = 'GPT-5.4 · AI Gateway · Team Alpha' },
        [ordered]@{ id = 'gpt-6-luna'; provider = 'aigw-alpha'; name = 'GPT-6 Luna · AI Gateway · Team Alpha' },
        [ordered]@{ id = 'gpt-4.1-mini'; provider = 'aigw-intern'; name = 'GPT-4.1 mini · AI Gateway · Team Intern' },
        [ordered]@{ id = 'gpt-5.4'; provider = 'aigw-intern'; name = 'GPT-5.4 · AI Gateway · Team Intern (not allowed)' },
        [ordered]@{ id = 'gpt-6-luna'; provider = 'aigw-intern'; name = 'GPT-6 Luna · AI Gateway · Team Intern (not allowed)' }
    )
}

New-Item -ItemType Directory -Force $OutDir | Out-Null
$path = Join-Path $OutDir 'providers.json'
$config | ConvertTo-Json -Depth 6 | Set-Content $path -Encoding utf8NoBOM
Write-Host "Written: $path  (gateway: $baseUrl)" -ForegroundColor Green
# Decode the token's exp claim and warn if it expires soon.
# 解码 Token 的 exp 声明，即将过期时给出提醒
$p = $internToken.Split('.')[1].Replace('-', '+').Replace('_', '/'); $p += '=' * ((4 - $p.Length % 4) % 4)
$exp = [DateTimeOffset]::FromUnixTimeSeconds(([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($p)) | ConvertFrom-Json).exp).ToLocalTime()
$left = [int]($exp - [DateTimeOffset]::Now).TotalMinutes
Write-Host ("Team Intern Entra token expires at {0:HH:mm} ({1} min left). Re-run this script if the demo starts later." -f $exp, $left) -ForegroundColor $(if ($left -lt 30) { 'Yellow' } else { 'Green' })
Write-Host "Use it:  `$env:COPILOT_PROVIDERS_CONFIG = '$path'; copilot --model aigw-alpha/gpt-5.4"
