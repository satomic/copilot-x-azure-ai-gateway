**English** | [简体中文](README.zh-CN.md)

# GitHub Copilot × Azure AI Gateway

> Developers keep using GitHub Copilot as usual, while the enterprise uses **Azure AI Gateway** to centrally govern **who can use which model, how much, and at what cost**.

[Azure AI Gateway](https://ai.gateway.azure.com/docs) became generally available at **Microsoft Ignite 2026** as a standalone Azure service (`Microsoft.ApiManagement/aigateways`, no APIM instance required). This repository is a complete, reproducible demo: **GitHub Copilot CLI** connects to Azure AI Gateway through BYOK, and the gateway calls models in **Microsoft Foundry** using its managed identity.

![Architecture](docs/images/en/02-architecture.png)

## What you will see

| Scenario | Demo | Governance capability |
|---|---|---|
| 1. Developer experience unchanged | Copilot Agent edits code, writes tests and runs pytest through the gateway | Zero Foundry key distribution; the gateway accesses models with managed identity |
| 2. Who can use which model | An intern calling gpt-5.4 with an Entra identity is rejected (403) | Entra RBAC per model alias |
| 3. Nobody can hog capacity | Consecutive requests return 429 + Retry-After | Per-caller token limits |
| 4. How much was spent | Portal Monitoring and a KQL report | Tokens and estimated cost by team × model |

![Direct vs gateway](docs/images/en/03-direct-vs-gateway.png)

## Quick Start

### Prerequisites

* An Azure subscription with **Owner** (or Contributor + Role Based Access Control Administrator) on the target resource group
* An existing **Microsoft Foundry** account in the same resource group, with model deployments `gpt-5.4`, `gpt-4.1-mini` and `gpt-6-luna` (GlobalStandard). If your deployment names or versions differ, edit the `models` parameter in [infra/main.bicep](infra/main.bicep)
* [PowerShell 7](https://learn.microsoft.com/powershell/scripting/install/installing-powershell) and [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) 2.75 or later
* [GitHub Copilot CLI](https://docs.github.com/copilot/how-tos/set-up/install-copilot-cli) (`winget install GitHub.Copilot`); Copilot Business / Enterprise requires an admin to allow custom models
* Python and pytest (Copilot runs the tests in scenario 1)

### Deploy (about 5 minutes)

```powershell
git clone https://github.com/satomic/copilot-x-azure-ai-gateway
cd copilot-x-azure-ai-gateway
az login

# Optional: validate only, no resources are created
.\scripts\deploy.ps1 -ResourceGroup <resource-group> -FoundryAccountName <foundry-account> -ValidateOnly

# Deploy the gateway, model aliases, team credentials, per-model authorization, token limits, cost limits and telemetry
.\scripts\deploy.ps1 -ResourceGroup <resource-group> -FoundryAccountName <foundry-account>
```

Team Intern uses **your own Entra identity** by default, so a single presenter can demo both teams.

### Run the demo

```powershell
.\scripts\setup-copilot-byok.ps1                                       # Generate providers.json for Copilot CLI (written to your user profile)
$env:COPILOT_PROVIDERS_CONFIG = "$HOME\.copilot-aigw-demo\providers.json"
.\scripts\test-gateway.ps1                                             # Smoke test: 200 / 403 / 200 / 401
```

Then follow the [demo script](docs/demo-script.md) to run the 4 scenarios in order; each scenario includes tested expected results.

## Documentation

| Document | Contents |
|---|---|
| [Demo script](docs/demo-script.md) | Commands, expected results and talking points for the 4 scenarios |
| [Configuration guide](docs/configuration-guide.md) | Background (Ignite 2026), Azure AI Gateway vs APIM, direct Foundry vs through the gateway, deployment, Copilot configuration, monitoring, lessons learned, security and cost |
| [Technical guide](docs/technical-guide.md) | Explains every concept and parameter in the demo: `providers.json`, `--model`, aliases, API key vs Entra, token bucket rate limiting, cost limits, telemetry fields |

Chinese versions: [演示脚本](docs/演示脚本.md), [配置指南](docs/配置指南.md), [技术说明](docs/技术说明.md).

## Repository layout

```
├─ infra/          main.bicep, main.bicepparam: gateway, models, aliases, token limits, API keys, per-alias authorization, App Insights
├─ scripts/        deploy.ps1 one-click deployment; demo scripts such as test-gateway, demo-allowlist, demo-429, show-usage
├─ demo-app/       pricing.py, the sample code used in scenario 1
└─ docs/           Documentation (English and Chinese) and images (English in images/en/)
```

## Cost and cleanup

* **Azure AI Gateway**: the first 10,000 requests per gateway per month are free; billing starts on 2027-01-01. See the [configuration guide](docs/configuration-guide.md#10-cost-and-cleanup)
* Model calls are billed as Foundry tokens; BYOK calls do not consume GitHub premium requests
* Application Insights and Log Analytics are billed by data volume

```powershell
az aigateway delete -g <resource-group> -n aigw-copilot-demo --yes
az monitor app-insights component delete -g <resource-group> -a aigw-copilot-demo-insights
az monitor log-analytics workspace delete -g <resource-group> -n aigw-copilot-demo-logs --yes
Remove-Item "$HOME\.copilot-aigw-demo" -Recurse
```

## References

* [What's new in Azure API Management at Microsoft Ignite 2026](https://techcommunity.microsoft.com/blog/integrationsonazureblog/whats-new-in-azure-api-management-at-microsoft-ignite-2026/4574194)
* [Azure AI Gateway is now generally available](https://techcommunity.microsoft.com/blog/integrationsonazureblog/azure-ai-gateway-is-now-generally-available-ship-faster-stay-in-control/4572644)
* [Azure/aigateway](https://github.com/Azure/aigateway): the official CLI, Skills and Labs; [Lab 24](https://github.com/Azure/aigateway/tree/main/labs/24-github-copilot-byok) covers GitHub Copilot BYOK

> This repository is sample code for demo purposes, not an official Microsoft product, and is provided under the [MIT License](LICENSE). For production, follow the security recommendations in the configuration guide.