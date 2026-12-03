#Requires -Version 7.0
param(
    [string]$ResourceGroup,
    [string]$GatewayName
)
. "$PSScriptRoot\_common.ps1"
$ResourceGroup, $GatewayName = Resolve-DemoTarget $ResourceGroup $GatewayName
# Read each team's Azure AI Gateway runtime API key (demo only, never commit them to source control).
# The gateway's built-in master key is excluded.
# 读取各团队的 Azure AI Gateway 运行时 API Key（演示用，切勿提交到代码仓库）
# 不包含网关自带的 master key
$names = az aigateway api-key list -g $ResourceGroup --gateway-name $GatewayName --query "[?name!='master'].name" -o tsv
foreach ($team in $names) {
    $key = az aigateway api-key list-secrets -g $ResourceGroup --gateway-name $GatewayName -n $team --query primaryKey -o tsv
    [pscustomobject]@{ Team = $team; Key = $key }
}
