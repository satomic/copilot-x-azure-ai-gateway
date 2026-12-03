#Requires -Version 7.0
# Shared fast-lookup helpers for the demo scripts: call the ARM / Log Analytics REST APIs directly
# to avoid the 7 to 14 second load overhead of each az aigateway / az role call (keeps the live demo snappy).
# 演示脚本共用的快速查询函数：直接调用 ARM / Log Analytics REST API，
# 避免每次 az aigateway / az role 调用 7 到 14 秒的加载开销（现场演示不冷场）
$script:ApiVersion = '2026-11-01'
$script:SettingsPath = Join-Path $HOME '.copilot-aigw-demo\settings.json'

# deploy.ps1 saves the resource group and gateway name to settings.json in the user profile, so other scripts need no parameters.
# deploy.ps1 把资源组和网关名写到用户目录的 settings.json，其他脚本无需再传参数
function Get-DemoSettings {
    if (Test-Path $script:SettingsPath) { Get-Content $script:SettingsPath -Raw | ConvertFrom-Json } else { [pscustomobject]@{} }
}

# Resolution order: explicit parameter > environment variable > settings.json
# 解析顺序：显式参数 > 环境变量 > settings.json
function Resolve-DemoTarget([string]$ResourceGroup, [string]$GatewayName) {
    $s = Get-DemoSettings
    $rg = if ($ResourceGroup) { $ResourceGroup } elseif ($env:AIGW_RESOURCE_GROUP) { $env:AIGW_RESOURCE_GROUP } else { $s.ResourceGroup }
    $gw = if ($GatewayName) { $GatewayName } elseif ($env:AIGW_GATEWAY_NAME) { $env:AIGW_GATEWAY_NAME } else { $s.GatewayName }
    if (-not $rg -or -not $gw) {
        throw "Gateway not configured. Run .\scripts\deploy.ps1 first, or pass -ResourceGroup and -GatewayName."
    }
    return $rg, $gw
}

# Get an access token for the given resource from the current az login context.
# 用当前 az 登录上下文获取指定资源的访问令牌
function Get-AzToken([string]$Resource) {
    az account get-access-token --resource $Resource --query accessToken -o tsv
}

# Return the gateway resource ID, the OpenAI-compatible base URL and ARM auth headers.
# 返回网关资源 ID、OpenAI 兼容的 Base URL 以及 ARM 认证头
function Get-GatewayContext([string]$ResourceGroup, [string]$GatewayName) {
    $arm = Get-AzToken 'https://management.azure.com'
    $sub = az account show --query id -o tsv
    $id = "/subscriptions/$sub/resourceGroups/$ResourceGroup/providers/Microsoft.ApiManagement/aigateways/$GatewayName"
    $h = @{ Authorization = "Bearer $arm" }
    $gw = Invoke-RestMethod "https://management.azure.com$id`?api-version=$script:ApiVersion" -Headers $h
    [pscustomobject]@{
        Id         = $id
        BaseUrl    = "https://$($gw.properties.frontend.defaultHostname)/default/models/openai/v1"
        ArmHeaders = $h
    }
}

# List the model aliases in the default workspace.
# 列出默认工作区中的模型别名
function Get-GatewayAliases($Context) {
    (Invoke-RestMethod "https://management.azure.com$($Context.Id)/workspaces/default/aliases?api-version=$script:ApiVersion" -Headers $Context.ArmHeaders).value
}

# Decode the JWT payload (base64url) and return the caller's Entra Object ID (oid claim).
# 解码 JWT 载荷（base64url），返回调用方的 Entra Object ID（oid 声明）
function Get-TokenObjectId([string]$Jwt) {
    $p = $Jwt.Split('.')[1].Replace('-', '+').Replace('_', '/')
    $p += '=' * ((4 - $p.Length % 4) % 4)
    ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($p)) | ConvertFrom-Json).oid
}
