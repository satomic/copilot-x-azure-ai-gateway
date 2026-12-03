using 'main.bicep'

// Passed in by scripts/deploy.ps1 via environment variables; no personal environment info is stored in the repo
// 由 scripts/deploy.ps1 通过环境变量传入，仓库中不保存任何个人环境信息
param gatewayName = readEnvironmentVariable('AIGW_GATEWAY_NAME', 'aigw-copilot-demo')
param foundryAccountName = readEnvironmentVariable('AIGW_FOUNDRY_ACCOUNT')

// Team Intern: defaults to the deployer's own Entra identity (Object ID); only allowed to call gpt-4.1-mini
// Team Intern：默认使用部署者本人的 Entra 身份（Object ID），只允许调用 gpt-4.1-mini
param entraTeams = [
  {
    name: 'team-intern'
    principalId: readEnvironmentVariable('AIGW_INTERN_OBJECT_ID')
    principalType: 'User'
    allowedAliases: ['gpt-4-1-mini']
    monthlyBudgetUsd: 20
  }
]
