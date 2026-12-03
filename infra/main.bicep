// Azure AI Gateway (standalone service, GA at Ignite 2026) for GitHub Copilot BYOK
// Deploy: .\scripts\deploy.ps1 -ResourceGroup <rg> -FoundryAccountName <foundry>
//         (equivalent to az deployment group create + scripts/post-deploy.ps1; parameters in main.bicepparam)
// Azure AI Gateway（独立服务，Ignite 2026 GA）for GitHub Copilot BYOK
// 部署：.\scripts\deploy.ps1 -ResourceGroup <rg> -FoundryAccountName <foundry>
//      （等效于 az deployment group create + scripts/post-deploy.ps1，参数见 main.bicepparam）

// 部署区域，需为 Azure AI Gateway 支持的区域
@description('Deployment region; must be a region supported by Azure AI Gateway')
param location string = resourceGroup().location

// Azure AI Gateway 名称
@description('Azure AI Gateway name')
param gatewayName string

// 已有的 Foundry (AIServices) 账户名称，需与网关位于同一资源组
@description('Name of an existing Foundry (AIServices) account in the same resource group as the gateway')
param foundryAccountName string

// 要通过网关发布的 Foundry 部署。alias 为客户端请求中的 model；tokensPerMinute 为每个调用方的 TPM（0 表示不限）
@description('Foundry deployments to publish through the gateway. The alias is the model name clients send; tokensPerMinute is the per-caller TPM (0 means unlimited)')
param models array = [
  { deployment: 'gpt-5.4', version: '2026-03-05', aliasResource: 'gpt-5-4', tokensPerMinute: 0 }
  { deployment: 'gpt-4.1-mini', version: '2025-04-14', aliasResource: 'gpt-4-1-mini', tokensPerMinute: 5000 }
  // Team Alpha only: the API key is valid for all aliases; Entra teams are not granted on this alias and get 403
  // 仅限 Team Alpha：API Key 对所有别名有效；Entra 团队未在该别名上授权，调用返回 403
  { deployment: 'gpt-6-luna', version: '2026-09-22', aliasResource: 'gpt-6-luna', tokensPerMinute: 0 }
]

// 使用网关 API Key 的团队（Key 对所有已发布模型有效）
@description('Teams that use a gateway API key (the key is valid for all published models)')
param apiKeyTeams array = [
  { name: 'team-alpha', displayName: 'Team Alpha (正式开发团队)', monthlyBudgetUsd: 500 }
]

// 使用 Entra ID 的团队：只在 allowedAliases 上授予 AI Gateway Models User，实现按模型的访问白名单
@description('Teams that use Entra ID: AI Gateway Models User is granted only on allowedAliases, giving a per-model access allowlist')
param entraTeams array = []

// 每个调用方默认的月度估算成本上限（美元）
@description('Default monthly estimated cost limit per caller (USD)')
param defaultMonthlyBudgetUsd int = 100

var foundryUserRoleId = '53ca6127-db72-4b80-b1b0-d745d6d5456d'
var modelsUserRoleId = 'a6b68e3d-a1f0-4c60-8678-237c050cf4ea'
var providerName = foundryAccountName

resource foundry 'Microsoft.CognitiveServices/accounts@2024-10-01' existing = {
  name: foundryAccountName
}

#disable-next-line BCP081
resource gateway 'Microsoft.ApiManagement/aigateways@2026-11-01' = {
  name: gatewayName
  location: location
  sku: { name: 'Standard' }
  identity: { type: 'SystemAssigned' }
  properties: {}
}

// Gateway managed identity -> Foundry: Foundry User (clients never receive a Foundry key)
// 网关托管身份 -> Foundry：Foundry User（客户端永远拿不到 Foundry Key）
resource gatewayToFoundry 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(foundry.id, gateway.id, foundryUserRoleId)
  scope: foundry
  properties: {
    principalId: gateway.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', foundryUserRoleId)
  }
}

#disable-next-line BCP081
resource apiKeys 'Microsoft.ApiManagement/aigateways/apiKeys@2026-11-01' = [
  for t in apiKeyTeams: {
    parent: gateway
    name: t.name
    properties: { displayName: t.displayName }
  }
]

// The default workspace is created implicitly by the service and does not support PUT; the workspace cost limit is set by scripts/post-deploy.ps1
// 默认工作区由服务隐式创建，不支持 PUT；工作区级成本上限由 scripts/post-deploy.ps1 设置
#disable-next-line BCP081
resource workspace 'Microsoft.ApiManagement/aigateways/workspaces@2026-11-01' existing = {
  parent: gateway
  name: 'default'
}

#disable-next-line BCP081
resource provider 'Microsoft.ApiManagement/aigateways/workspaces/modelProviders@2026-11-01' = {
  parent: workspace
  name: providerName
  properties: {
    displayName: providerName
    modelProviderType: 'Foundry'
    foundry: {
      endpoint: { url: foundry.properties.endpoint }
      resourceIds: [foundry.id]
    }
    authentication: {
      managedIdentity: { resource: 'https://cognitiveservices.azure.com/' }
    }
  }
  dependsOn: [gatewayToFoundry]
}

#disable-next-line BCP081
resource gatewayModels 'Microsoft.ApiManagement/aigateways/workspaces/modelProviders/models@2026-11-01' = [
  for m in models: {
    parent: provider
    name: m.deployment
    properties: {
      displayName: m.deployment
      supportedEndpoints: ['/openai/v1/chat/completions', '/openai/v1/responses']
      deployment: {
        resourceId: '${foundry.id}/deployments/${m.deployment}'
        modelName: m.deployment
        modelVersion: m.version
      }
    }
  }
]

// Aliases: the model name in client requests. Token limits are attached to aliases and counted per caller
// 别名：客户端请求中的 model 名称。Token 限额挂在别名上，按调用方计数
#disable-next-line BCP081
resource aliases 'Microsoft.ApiManagement/aigateways/workspaces/aliases@2026-11-01' = [
  for (m, i) in models: {
    parent: workspace
    name: m.aliasResource
    properties: {
      aliasName: m.deployment
      backendModels: [{ resourceId: gatewayModels[i].id, priority: 0, weight: 100 }]
      policies: m.tokensPerMinute > 0
        ? [{ type: 'tokenLimit', scope: 'resource', count: m.tokensPerMinute, period: 'minute', counterKey: ['identity'] }]
        : []
    }
  }
]

// Entra teams: grant AI Gateway Models User only on the allowed aliases
// Entra 团队：只在允许的别名上授予 AI Gateway Models User
var entraGrants = flatten(map(entraTeams, t => map(t.allowedAliases, a => { principalId: t.principalId, principalType: t.principalType, alias: a })))

#disable-next-line BCP081
resource grantAliases 'Microsoft.ApiManagement/aigateways/workspaces/aliases@2026-11-01' existing = [
  for g in entraGrants: {
    parent: workspace
    name: g.alias
  }
]

resource entraAliasGrants 'Microsoft.Authorization/roleAssignments@2022-04-01' = [
  for (g, i) in entraGrants: {
    name: guid(gateway.id, g.alias, g.principalId, modelsUserRoleId)
    scope: grantAliases[i]
    properties: {
      principalId: g.principalId
      principalType: g.principalType
      roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', modelsUserRoleId)
    }
    dependsOn: [aliases]
  }
]

// Telemetry target: Application Insights with OTLP ingestion enabled (read by the gateway Monitoring dashboard)
// 遥测目标：开启 OTLP 接入的 Application Insights（网关 Monitoring 仪表板读取它）
resource law 'Microsoft.OperationalInsights/workspaces@2023-09-01' = {
  name: '${gatewayName}-logs'
  location: location
  properties: {
    sku: { name: 'PerGB2018' }
    retentionInDays: 30
  }
}

resource appInsights 'Microsoft.Insights/components@2020-02-02' = {
  name: '${gatewayName}-insights'
  location: location
  kind: 'web'
  properties: {
    Application_Type: 'web'
    WorkspaceResourceId: law.id
    #disable-next-line BCP037
    AzureMonitorWorkspaceIngestionMode: 'Enabled'
  }
}

output gatewayName string = gateway.name
output copilotBaseUrl string = 'https://${gateway.properties.frontend.defaultHostname}/default/models/openai/v1'
output appInsightsName string = appInsights.name
// Used by post-deploy.ps1 to set the workspace-level cost limit
// 供 post-deploy.ps1 设置工作区级成本上限
output costLimitOverrides array = concat(
  map(apiKeyTeams, t => { apiKeyResourceId: '${gateway.id}/apiKeys/${t.name}', amount: t.monthlyBudgetUsd }),
  map(entraTeams, t => { claims: { tid: tenant().tenantId, oid: t.principalId }, amount: t.monthlyBudgetUsd })
)
output defaultMonthlyBudgetUsd int = defaultMonthlyBudgetUsd
