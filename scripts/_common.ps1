#Requires -Version 7.0
# 演示脚本共用的快速查询函数：直接调用 ARM / Log Analytics REST API，
# 避免每次 az aigateway / az role 调用 7 到 14 秒的加载开销（现场演示不冷场）
$script:ApiVersion = '2026-11-01'
$script:SettingsPath = Join-Path $HOME '.copilot-aigw-demo\settings.json'

# deploy.ps1 把资源组和网关名写到用户目录的 settings.json，其他脚本无需再传参数
function Get-DemoSettings {
    if (Test-Path $script:SettingsPath) { Get-Content $script:SettingsPath -Raw | ConvertFrom-Json } else { [pscustomobject]@{} }
}

function Resolve-DemoTarget([string]$ResourceGroup, [string]$GatewayName) {
    $s = Get-DemoSettings
    $rg = if ($ResourceGroup) { $ResourceGroup } elseif ($env:AIGW_RESOURCE_GROUP) { $env:AIGW_RESOURCE_GROUP } else { $s.ResourceGroup }
    $gw = if ($GatewayName) { $GatewayName } elseif ($env:AIGW_GATEWAY_NAME) { $env:AIGW_GATEWAY_NAME } else { $s.GatewayName }
    if (-not $rg -or -not $gw) {
        throw "Gateway not configured. Run .\scripts\deploy.ps1 first, or pass -ResourceGroup and -GatewayName."
    }
    return $rg, $gw
}

function Get-AzToken([string]$Resource) {
    az account get-access-token --resource $Resource --query accessToken -o tsv
}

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

function Get-GatewayAliases($Context) {
    (Invoke-RestMethod "https://management.azure.com$($Context.Id)/workspaces/default/aliases?api-version=$script:ApiVersion" -Headers $Context.ArmHeaders).value
}

function Get-TokenObjectId([string]$Jwt) {
    $p = $Jwt.Split('.')[1].Replace('-', '+').Replace('_', '/')
    $p += '=' * ((4 - $p.Length % 4) % 4)
    ([Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($p)) | ConvertFrom-Json).oid
}
