# GitHub Copilot × Azure AI Gateway

> 开发者照常使用 GitHub Copilot，企业通过 **Azure AI Gateway** 统一管理**谁能用哪个模型、用多少、花多少**。

[Azure AI Gateway](https://ai.gateway.azure.com/docs) 在 **Microsoft Ignite 2026** 正式 GA，成为独立的 Azure 服务（`Microsoft.ApiManagement/aigateways`，不需要 APIM 实例）。本仓库是一个完整、可复现的 Demo：**GitHub Copilot CLI** 通过 BYOK 连接 Azure AI Gateway，再由网关用托管身份调用 **Microsoft Foundry** 中的模型。

![架构](docs/images/02-architecture.png)

## 你会看到什么

| 场景 | 演示内容 | 治理能力 |
|---|---|---|
| 1. 开发体验不变 | Copilot Agent 经网关完成改代码、写测试、跑 pytest | 零 Foundry Key 分发，网关托管身份访问模型 |
| 2. 谁能用哪个模型 | 实习生用 Entra 身份调用 gpt-5.4 被拒绝（403） | 按模型别名的 Entra RBAC |
| 3. 谁也不能挤占资源 | 连续请求后返回 429 + Retry-After | 按调用方的 Token 限额 |
| 4. 花了多少 | 门户 Monitoring 与 KQL 报表 | 按团队 × 模型的 Token 和估算成本 |

![直连 vs 网关](docs/images/03-direct-vs-gateway.png)

## 快速开始

### 前置条件

* Azure 订阅，对目标资源组有 **Owner**（或 Contributor + Role Based Access Control Administrator）权限
* 同一资源组中已有一个 **Microsoft Foundry** 账户，并创建了模型部署 `gpt-5.4`、`gpt-4.1-mini`、`gpt-6-luna`（GlobalStandard）。部署名或版本不同时，修改 [infra/main.bicep](infra/main.bicep) 中的 `models` 参数
* [PowerShell 7](https://learn.microsoft.com/powershell/scripting/install/installing-powershell)、[Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) 2.75 及以上
* [GitHub Copilot CLI](https://docs.github.com/copilot/how-tos/set-up/install-copilot-cli)（`winget install GitHub.Copilot`）；Copilot Business / Enterprise 需要管理员允许自定义模型
* Python 和 pytest（场景 1 中由 Copilot 运行测试）

### 部署（约 5 分钟）

```powershell
git clone https://github.com/satomic/copilot-x-azure-ai-gateway
cd copilot-x-azure-ai-gateway
az login

# 可选：只校验，不创建资源
.\scripts\deploy.ps1 -ResourceGroup <resource-group> -FoundryAccountName <foundry-account> -ValidateOnly

# 部署网关、模型别名、团队凭据、按模型授权、Token 限额、成本上限和遥测
.\scripts\deploy.ps1 -ResourceGroup <resource-group> -FoundryAccountName <foundry-account>
```

Team Intern 默认使用**你自己的 Entra 身份**，这样一个人就能演示两个团队。

### 运行 Demo

```powershell
.\scripts\setup-copilot-byok.ps1                                       # 生成 Copilot CLI 的 providers.json（写在用户目录）
$env:COPILOT_PROVIDERS_CONFIG = "$HOME\.copilot-aigw-demo\providers.json"
.\scripts\test-gateway.ps1                                             # 冒烟测试：200 / 403 / 200 / 401
```

然后按 [演示脚本](docs/演示脚本.md) 依次运行 4 个场景，每个场景都附有实测的预期结果。

## 文档

| 文档 | 内容 |
|---|---|
| [演示脚本](docs/演示脚本.md) | 4 个场景的命令、预期结果和看点 |
| [配置指南](docs/配置指南.md) | 背景（Ignite 2026）、Azure AI Gateway 与 APIM 的区别、直连 Foundry 与经网关的对比、部署、Copilot 配置、监控、踩坑记录、安全与成本 |
| [技术说明](docs/技术说明.md) | 逐项解释 Demo 涉及的概念和参数：`providers.json`、`--model`、别名、API Key 与 Entra、令牌桶限流、成本上限、遥测字段 |
| [演示 PPT](docs/GitHub-Copilot-x-Azure-AI-Gateway.pptx) | 微软 Fluent 风格的演示文稿，含完整讲稿 |

## 仓库结构

```
├─ infra/          main.bicep、main.bicepparam：网关、模型、别名、Token 限额、API Key、按别名授权、App Insights
├─ scripts/        deploy.ps1 一键部署；test-gateway、demo-allowlist、demo-429、show-usage 等演示脚本
├─ demo-app/       场景 1 使用的示例代码 pricing.py
└─ docs/           文档、配图和 PPT
```

## 费用与清理

* **Azure AI Gateway**：每个网关每月前 10,000 次请求免费，2027-01-01 起开始收费，详见 [配置指南](docs/配置指南.md#10-成本与清理)
* 模型调用按 Foundry Token 计费；BYOK 调用不消耗 GitHub premium requests
* Application Insights 和 Log Analytics 按数据量计费

```powershell
az aigateway delete -g <resource-group> -n aigw-copilot-demo --yes
az monitor app-insights component delete -g <resource-group> -a aigw-copilot-demo-insights
az monitor log-analytics workspace delete -g <resource-group> -n aigw-copilot-demo-logs --yes
Remove-Item "$HOME\.copilot-aigw-demo" -Recurse
```

## 参考资料

* [What's new in Azure API Management at Microsoft Ignite 2026](https://techcommunity.microsoft.com/blog/integrationsonazureblog/whats-new-in-azure-api-management-at-microsoft-ignite-2026/4574194)
* [Azure AI Gateway is now generally available](https://techcommunity.microsoft.com/blog/integrationsonazureblog/azure-ai-gateway-is-now-generally-available-ship-faster-stay-in-control/4572644)
* [Azure/aigateway](https://github.com/Azure/aigateway)：官方 CLI、Skills 和 Labs，其中 [Lab 24](https://github.com/Azure/aigateway/tree/main/labs/24-github-copilot-byok) 介绍 GitHub Copilot BYOK

> 本仓库是演示用的示例代码，不是微软官方产品，按 [MIT License](LICENSE) 提供。生产环境请参考配置指南中的安全建议。
