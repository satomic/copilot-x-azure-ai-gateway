**English** | [简体中文](配置指南.md)

# GitHub Copilot × Azure AI Gateway Configuration Guide

> Use **GitHub Copilot CLI (BYOK)** to call **Microsoft Foundry** models through **Azure AI Gateway (the standalone service that went GA at Ignite 2026)** and get enterprise-grade governance: team identities, per-model authorization, token limits, cost limits, usage and estimated-cost metering, and zero distribution of Foundry keys.
>
> Every configuration in this guide has been tested end to end (2026-11-27). The examples use the resource names below; replace them with your own:
>
> | Item | Example value |
> |---|---|
> | Resource group / Region | `rg-aigw-copilot-demo` / East US 2 |
> | Azure AI Gateway | `aigw-copilot-demo` (`Microsoft.ApiManagement/aigateways`, SKU Standard) |
> | Runtime endpoint | `https://<gateway-host>` (assigned automatically when the gateway is created, in the form `aigw-xxxxx-<random-string>.eastus2-01.ai.gateway.azure.com`) |
> | Foundry | `<your-foundry>` (`gpt-5.4`, `gpt-4.1-mini`, `gpt-6-luna`, GlobalStandard) |
> | Monitoring | Application Insights `aigw-copilot-demo-insights` (OTLP ingestion) |
> | Tools | Copilot CLI 1.0.114 or later, Azure CLI 2.93, `az aigateway` extension 1.0.0b34 |

---

## 0. Background and Concepts

### 0.1 Ignite 2026: Azure AI Gateway Is Generally Available

At **Microsoft Ignite 2026 (2026-11-17)**, Microsoft announced that **Azure AI Gateway is generally available as a standalone Azure service**. It was previously in public preview as "the AI Gateway layer of Azure API Management". With GA it becomes an independent product whose roadmap is entirely focused on AI:

* **Models and tools across providers**: call Foundry, Azure OpenAI, OpenAI, Anthropic and others through unified model aliases, with priority/weight-based routing, failover, and Model Router (preview). It can federate MCP servers and turn OpenAPI / APIM APIs into MCP tools.
* **Governance and observability**: built-in Entra ID roles control who can use which models and tools; tokens and estimated cost are tracked per user/team/app/agent; data is exported through OpenTelemetry to Application Insights and other destinations.
* **Cost control**: cost limits (new requests are rejected once the budget is reached), token limits, and request rate limits.
* **Fully managed, pay-as-you-go**: created in about 1 minute; the first 10,000 requests per gateway per month are free, and billing starts on **2027-01-01**.

At the same event, Azure API Management also received updates (Unified Model API GA on the v2 SKUs, GA of the integration with Microsoft Agent 365, and more).

> 📰 Original announcements:
> * [What's new in Azure API Management at Microsoft Ignite 2026](https://techcommunity.microsoft.com/blog/integrationsonazureblog/whats-new-in-azure-api-management-at-microsoft-ignite-2026/4574194)
> * [Azure AI Gateway is now generally available: Ship faster, stay in control](https://techcommunity.microsoft.com/blog/integrationsonazureblog/azure-ai-gateway-is-now-generally-available-ship-faster-stay-in-control/4572644)

### 0.2 How Does Azure AI Gateway Relate to APIM?

Since Ignite 2026, an "AI gateway" on Azure can take two forms. **This demo uses the standalone Azure AI Gateway and does not depend on an APIM instance.**

![Two forms of an AI gateway](images/en/01-ai-gateway-two-forms.png)

| | ① APIM + AI Gateway capabilities | ② Azure AI Gateway (**used in this demo**) |
|---|---|---|
| Resource type | `Microsoft.ApiManagement/service` | `Microsoft.ApiManagement/aigateways` (same resource provider namespace, but a separate resource) |
| Configuration | Policy XML (`llm-token-limit`, etc.), Product / Subscription | Model aliases, built-in token / cost / rate policies, API keys, Entra roles; via portal, `az aigateway`, Bicep, REST |
| Caller authentication | Subscription keys, `validate-jwt`, etc. | Gateway API key or Entra ID (`Authorization: Bearer`) |
| Monitoring | App Insights custom metrics + self-built Workbook | OpenTelemetry export, built-in **Monitoring** dashboard in the gateway portal (including estimated cost) |
| Pricing | Fixed hourly fee per APIM SKU | Per request volume, 10,000 free requests per month |
| Best for | Existing APIM users, unified governance with enterprise APIs, highly customized policies | Governing only AI models and MCP tools, ready to use out of the box with no operations overhead |

### 0.3 BYOK Through AI Gateway vs. Configuring the Foundry Endpoint Directly

![Direct vs. gateway](images/en/03-direct-vs-gateway.png)

| Dimension | Option A: Direct to Foundry | Option B: Through Azure AI Gateway |
|---|---|---|
| **Key security** | The Foundry key is distributed to every developer machine: large leak surface, hard to rotate | The Foundry key **never leaves the cloud**: the gateway accesses Foundry with a managed identity. Developers get a team API key (can be disabled individually and given an expiry) or use their Entra identity directly |
| **Identity and attribution** | One shared key, no way to tell who is using it | Every request carries the caller identity (API key name or Entra `oid`), visible directly in telemetry |
| **Model access control** | Anyone can call any deployment in the account | Entra role **AI Gateway Models User granted per alias**; models without the role return 403 |
| **Quota and fairness** | Only deployment-level TPM; a single agent can exhaust it | **Token limits on aliases are counted per caller**, so callers do not affect each other; exceeding the limit returns 429 + Retry-After |
| **Cost** | Only a grand total | **Estimated cost** per request (`x-cost-per-month-consumed` response header + telemetry); **monthly cost limits** can set different budgets per team |
| **Availability / evolution** | Changing models or regions requires changing every client | Multiple models can sit behind an alias for priority/weight routing and failover, with no client changes |
| **Observability** | None | OpenTelemetry metrics / logs / traces, built-in Monitoring dashboard in the portal |

> **In one sentence**: going direct answers "can we use our own models?"; going through AI Gateway answers "can the enterprise let every developer use its own models **safely, under control, and with clear cost accounting**?"

---

## 1. Architecture

![Architecture](images/en/02-architecture.png)

| Step | Mechanism | On rejection |
|---|---|---|
| ① Authentication | `Authorization: Bearer <gateway API key or Entra token>` | 401 |
| ② Per-alias authorization | Entra callers need the **AI Gateway Models User** role on the alias (API keys are valid for all aliases) | 403 |
| ③ Token limit | Alias policy `tokenLimit`, `counterKey: identity` (separate counter for each key / each Entra identity) | 429 + Retry-After |
| ④ Cost limit | Workspace policy `costLimit` (monthly, per caller), with budget overrides per API key / Entra identity | Rejected when over budget |
| ⑤ Backend call | Gateway managed identity (Foundry User role) calls Foundry `/openai/v1` | N/A |
| ⑥ Telemetry | OpenTelemetry → Application Insights (OTLP), Monitoring dashboard in the portal | N/A |

The two teams in the demo:

| Team | Authentication | Allowed models | Token limit | Monthly budget |
|---|---|---|---|---|
| **Team Alpha** (production development) | Gateway API key `team-alpha` | `gpt-5.4`, `gpt-6-luna`, `gpt-4.1-mini` (the key is valid for all aliases) | `gpt-5.4`, `gpt-6-luna` unlimited | $500 |
| **Team Intern** (interns) | Entra ID (the currently signed-in user in the demo) | `gpt-4.1-mini` only (role granted only on that alias) | `gpt-4.1-mini`: 5,000 TPM / caller | $20 |
| Other callers | N/A | N/A | N/A | $100 (default) |

> Why does Team Intern use Entra ID? **A gateway API key is valid for the entire gateway and cannot be scoped to a specific model**; per-model authorization requires Entra roles. This is also the recommended approach for production: authorize per person or per group, with no shared keys.

---

## 2. Project Structure

```
.
├─ infra/
│  ├─ main.bicep          # Gateway, Foundry models, aliases + token limits, API key, Entra per-alias authorization, App Insights (OTLP)
│  └─ main.bicepparam     # Parameters (teams, budgets, Entra identity), passed in by deploy.ps1 via environment variables
├─ scripts/
│  ├─ deploy.ps1              # One-click deployment: environment checks + Bicep + post-deploy, and writes the deployment target to ~/.copilot-aigw-demo/settings.json
│  ├─ post-deploy.ps1         # After deployment: workspace cost limit + telemetry onboarding
│  ├─ connect-telemetry.ps1   # Connect Application Insights (OTLP + DCR role + exporter)
│  ├─ setup-copilot-byok.ps1  # Generate Copilot CLI providers.json
│  ├─ get-team-keys.ps1       # Read team API keys
│  ├─ test-gateway.ps1        # Smoke test (200 / 403 / 200 / 401)
│  ├─ demo-allowlist.ps1      # Demo: per-alias authorization
│  ├─ demo-429.ps1            # Demo: token limit
│  ├─ show-usage.ps1          # Demo: requests, governance events, and estimated cost by team × model
│  ├─ _common.ps1             # Shared by demo scripts: calls ARM / Log Analytics REST directly (4 to 6 times faster than az commands)
│  └─ reset-demo-app.ps1      # Reset the sample project before the demo
├─ demo-app/pricing.py        # Sample code for the demo
└─ docs/  configuration-guide.md · demo-script.md · images/
```

---

## 3. Prerequisites

| Requirement | Details |
|---|---|
| Azure permissions | **Owner** on the resource group (or Contributor + Role Based Access Control Administrator), because role assignments must be created |
| Resource providers | `Microsoft.ApiManagement`, `Microsoft.Insights`, **`Microsoft.Monitor`** (required for OTLP ingestion) registered |
| Azure CLI | **≥ 2.75** (required by the `az aigateway` extension). Install the extension: `Invoke-WebRequest https://aka.ms/aigateway-cli-install-ps -OutFile install.ps1; ./install.ps1` |
| Bicep | `az bicep install` |
| Foundry models | Must support **tool calling + streaming**. Create the deployments `gpt-5.4`, `gpt-4.1-mini`, `gpt-6-luna` (GlobalStandard) in advance in a Foundry account in the same resource group; if deployment names or versions differ, change the `models` parameter in `infra/main.bicep`. Policies in some enterprise tenants may block PTU deployments or certain regions |
| Region | Azure AI Gateway is available in 17 regions at GA, including East US 2 |
| Copilot CLI | `winget install GitHub.Copilot`. For Copilot Business / Enterprise, an administrator must allow custom models |

---

## 4. Deploy Azure AI Gateway

### 4.1 One-Click Deployment

```powershell
az login
# Validate only, without creating anything (optional)
.\scripts\deploy.ps1 -ResourceGroup rg-aigw-copilot-demo -FoundryAccountName <your-foundry> -ValidateOnly
# Actual deployment
.\scripts\deploy.ps1 -ResourceGroup rg-aigw-copilot-demo -FoundryAccountName <your-foundry>
```

`deploy.ps1` performs the following in order:

1. Environment checks: installs the `az aigateway` extension, registers resource providers, and checks that the Foundry deployments exist;
2. Deploys `infra/main.bicep`: gateway, models, aliases, token limits, API key, per-alias authorization, App Insights (with OTLP enabled). Team Intern uses the Entra identity of the **currently signed-in user** by default; use `-InternObjectId` to specify another user;
3. Writes the resource group and gateway name to `~/.copilot-aigw-demo/settings.json`, so no subsequent script needs parameters (you can still override with `-ResourceGroup`, `-GatewayName`, or the environment variables `AIGW_RESOURCE_GROUP`, `AIGW_GATEWAY_NAME`);
4. Runs `post-deploy.ps1`: workspace monthly cost limit + connecting telemetry to Application Insights.

The gateway itself is created in about 1 minute; the whole deployment takes about 3 to 5 minutes.

> Why is `post-deploy.ps1` still needed after Bicep?
> * The default workspace (`workspaces/default`) is created implicitly by the service and **does not support PUT**, so workspace-level policies can only be set through `az aigateway policy`.
> * The telemetry exporter depends on the OTLP endpoint that App Insights generates asynchronously and on a DCR role in the managed resource group, which Bicep cannot wait for. The official Lab 13 uses the same two-step approach.

### 4.2 What Gets Deployed

| Resource | Purpose |
|---|---|
| `Microsoft.ApiManagement/aigateways` `aigw-copilot-demo` (system-assigned managed identity) | The Azure AI Gateway itself |
| Role: gateway MI → Foundry **Foundry User** | The gateway calls models with its managed identity |
| `modelProviders/<your-foundry>` + `models/gpt-5.4`, `models/gpt-4.1-mini`, `models/gpt-6-luna` | Registers the Foundry deployments (Chat Completions + Responses) |
| `aliases/gpt-5-4` (aliasName `gpt-5.4`), `aliases/gpt-4-1-mini` (aliasName `gpt-4.1-mini`, tokenLimit 5,000/minute/caller), `aliases/gpt-6-luna` (aliasName `gpt-6-luna`, **Team Alpha only**: callable only with the API key; Team Intern has no role and gets 403) | The model names clients call |
| `apiKeys/team-alpha` | Team Alpha's runtime key |
| Role: Team Intern → **AI Gateway Models User**, scoped to `aliases/gpt-4-1-mini` | Per-alias authorization |
| Workspace policy `costLimit`: default $100/month, `team-alpha` $500, Team Intern (Entra `oid`) $20 | Per-team budgets |
| Log Analytics + Application Insights (`AzureMonitorWorkspaceIngestionMode: Enabled`) + telemetry exporter `appinsights` | Telemetry and the Monitoring dashboard |

### 4.3 Equivalent CLI Commands (for Understanding)

```powershell
$RG='rg-aigw-copilot-demo'; $GW='aigw-copilot-demo'
$FDY = az cognitiveservices account show -g $RG -n <your-foundry> --query id -o tsv

az aigateway create -g $RG -n $GW --location eastus2 --system-assigned true
# Connect a Foundry deployment with one command (automatically enables MI, grants Foundry User, creates provider and model)
az aigateway model create -g $RG --gateway-name $GW --foundry-resource-id $FDY --deployment gpt-5.4
# Publish an alias (the model in client requests)
az aigateway model-alias create -g $RG --gateway-name $GW -n gpt-5-4 --routing-name gpt-5.4 `
  --backend-model resource-id=<model-id> priority=0 weight=100
# Runtime API key
az aigateway api-key create -g $RG --gateway-name $GW -n team-alpha
# Monthly cost limit (per caller), with per-team overrides
az aigateway policy set-cost-limit -g $RG --gateway-name $GW --id team-monthly-budget `
  --amount 100 --period month --counter-key Identity --overrides '@overrides.json'
```

Example `overrides.json` (note that the API key resource ID does **not** include `/workspaces/default`):

```json
[
  { "apiKeyResourceId": "/subscriptions/<sub>/resourceGroups/<rg>/providers/Microsoft.ApiManagement/aigateways/<gw>/apiKeys/team-alpha", "amount": 500 },
  { "claims": { "tid": "<tenant-id>", "oid": "<intern-object-id>" }, "amount": 20 }
]
```

### 4.4 Smoke Test

```powershell
.\scripts\test-gateway.ps1
```

| # | Case | Expected | Actual |
|---|---|---|---|
| 1 | Team Alpha (API key) → gpt-5.4 | 200 | ✅ 200, estimated cost $0.00015 |
| 2 | Team Intern (Entra) → gpt-5.4 | 403 | ✅ 403 "Access denied … grant the required Azure role" |
| 3 | Team Intern (Entra) → gpt-4.1-mini | 200 | ✅ 200 |
| 4 | No credentials | 401 | ✅ 401 |

---

## 5. Configure GitHub Copilot CLI (BYOK)

### 5.1 Four Key Settings (Consistent with the Official Lab 24)

| Setting | Value | Details |
|---|---|---|
| Base URL | `https://<gateway-host>/default/models/openai/v1` | The gateway's OpenAI-compatible endpoint |
| Model | An alias, such as `gpt-5.4` | Copilot sends it in the request's `model` field and the gateway routes by alias. Name the alias after the model's common name so Copilot automatically applies that model's prompts and token limits |
| API | Responses for GPT-5.x (`wireApi: responses`), Chat Completions for others | The gateway supports both |
| Credentials | API key (`apiKey`) or Entra token (`bearerToken`) | Both are sent as `Authorization: Bearer` |

> **The gateway does not provide `GET /models`**, so the models must be listed manually in `providers.json`.

### 5.2 Generate the Configuration

```powershell
.\scripts\setup-copilot-byok.ps1
```

The generated `~\.copilot-aigw-demo\providers.json` (**written to the user directory, never committed to the code repository**):

```json
{
  "providers": [
    { "name": "aigw-alpha", "type": "openai", "wireApi": "responses",
      "baseUrl": "https://<gateway-host>/default/models/openai/v1",
      "apiKey": "<team-alpha API Key>" },
    { "name": "aigw-intern", "type": "openai",
      "baseUrl": "https://<gateway-host>/default/models/openai/v1",
      "bearerToken": "<Entra token: az account get-access-token --resource https://ai.gateway.azure.com>" }
  ],
  "models": [
    { "id": "gpt-5.4",      "provider": "aigw-alpha",  "name": "GPT-5.4 · AI Gateway · Team Alpha" },
    { "id": "gpt-4.1-mini", "provider": "aigw-intern", "name": "GPT-4.1 mini · AI Gateway · Team Intern" },
    { "id": "gpt-5.4",      "provider": "aigw-intern", "name": "GPT-5.4 · AI Gateway · Team Intern (not allowed)" }
  ]
}
```

> * The Entra token expires after about 60 to 90 minutes; rerun the script before the demo. `providers.json` only supports a static `bearerToken` and does not refresh it automatically.
> * In a real environment, each developer configures only **their own** provider; both teams are included here only to demonstrate switching.

### 5.3 Usage

```powershell
$env:COPILOT_PROVIDERS_CONFIG = "$HOME\.copilot-aigw-demo\providers.json"
copilot --model aigw-alpha/gpt-5.4                                   # Interactive mode (you can also switch with /model)
copilot --model aigw-alpha/gpt-5.4 -p "Explain pricing.py" --allow-all-tools   # Non-interactive
```

### 5.4 Tested Results

**Team Alpha: the agent completes a real coding task** (plan → read code → modify code → write tests → run pytest), with every model call going through the gateway:

![Team Alpha](images/en/05-cli-team-alpha.png)

**Team Intern: per-alias authorization**. Copilot CLI shows only a generic "Authentication failed (HTTP 403)" for 403, so a script is used to display the role assignments together with the raw message returned by the gateway:

![Per-alias authorization](images/en/06-allowlist-403.png)

**Token limit**: the `gpt-4.1-mini` alias limits each caller to 5,000 TPM and returns 429 + Retry-After when exceeded. The `x-cost-per-month-consumed` response header returns the estimated cost of the request:

![429](images/en/07-token-limit-429.png)

---

## 6. Monitoring, Metering, and Chargeback

### 6.1 Built-in Monitoring Dashboard in the Portal

Open [ai.gateway.azure.com](https://ai.gateway.azure.com) → select the gateway `aigw-copilot-demo` → **Monitoring**. It has five tabs, **Overview / Models / Tools / Policies / Traces**, where you can view tokens and **estimated cost** by model and API key, policy blocks (tokenLimit / costLimit), and a trace waterfall for individual requests.

### 6.2 KQL: Summary by Team × Model

```powershell
.\scripts\show-usage.ps1 -Since 24h
```

![Usage report](images/en/09-usage-report.png)

Core query (Log Analytics `aigw-copilot-demo-logs`):

```kusto
OTelLogs
| extend a = todynamic(Attributes)
| where isnotempty(tostring(a['gen_ai.request.model']))
| extend Team  = coalesce(tostring(a['azure.ai_gateway.api_key_id']),
                          tostring(a['azure.ai_gateway.identity.claims.oid'])),
         Model = tostring(a['gen_ai.request.model']),
         Status = tostring(a['http.response.status_code'])
| summarize Requests = count(), Denied403 = countif(Status == '403'), Throttled429 = countif(Status == '429'),
            EstCostUsd = sum(todouble(a['azure.ai_gateway.client.token.cost'])) by Team, Model
```

Based on tested data:

![Usage and estimated cost](images/en/08-usage-and-cost.png)

| Telemetry field | Meaning |
|---|---|
| `azure.ai_gateway.api_key_id` | API key caller (team) |
| `azure.ai_gateway.identity.claims.oid` / `tid` | Entra caller |
| `gen_ai.request.model` | Requested alias |
| `azure.ai_gateway.client.token.cost` / `azure.ai_gateway.currency` | Estimated cost (observed tokens × public price) |
| `azure.ai_gateway.routing.*` | Routed backend, priority, weight, circuit breaker state |
| `policy tokenLimit` / `policy costLimit` spans in traces | Policy enforcement |

> Estimated cost = observed tokens × public price. It is useful for tracking trends and comparing callers; for official financial data, rely on Azure Cost Management. Token counts are in the metrics (Azure Monitor workspace) and are shown directly in the portal dashboard.

---

## 7. Other Copilot Entry Points

| Entry point | Configuration |
|---|---|
| **VS Code** | Chat → Manage Models → add a Custom Endpoint (OpenAI Compatible); set the URL to `.../default/models/openai/v1/responses`, the model to the alias, and the API key to the gateway key |
| **GitHub enterprise BYOK** | Enterprise owner: AI controls → Copilot → Enable custom models → Custom models → Add API key (OpenAI Compatible, set the Base URL to the gateway address, add model names manually) |
| **Copilot SDK / GitHub Copilot app** | See the official [Lab 24](https://github.com/Azure/aigateway/tree/main/labs/24-github-copilot-byok) |
| **MCP tools** | The gateway can also publish MCP servers (`<gateway>/default/toolservers/<name>/mcp`), which Copilot calls with the same key; see the second half of Lab 24 and Lab 04 |

---

## 8. Notes and Pitfalls (Learned from Testing)

| # | Symptom | Cause / Resolution |
|---|---|---|
| 1 | `az aigateway` fails to install | Requires Azure CLI ≥ 2.75 (`winget upgrade Microsoft.AzureCLI`) |
| 2 | Subscription Owner gets 403 when calling the gateway | Owner does not include data-plane permissions; the **AI Gateway Models User / User** role is required, and it takes effect a few minutes after assignment |
| 3 | Role assignment succeeds but still 403 | The alias resource path is `.../workspaces/default/aliases/<name>` (not `modelAliases`). Assigning to the wrong scope still "succeeds", so get the ID with `az aigateway model-alias show --query id` |
| 4 | Want to restrict a team to certain models with an API key | **An API key is valid for the entire gateway**; per-model authorization requires Entra roles |
| 5 | Want different TPM for different API keys | `tokenLimit` does not support per-key overrides; `costLimit` does (`overrides`: `apiKeyResourceId` or Entra `claims`) |
| 6 | `costLimit.overrides[].apiKeyResourceId` fails validation | The correct format is `.../aigateways/<gw>/apiKeys/<name>`, **without** `/workspaces/default` |
| 7 | Bicep deployment fails with `MethodNotAllowed` (PUT workspaces/default) | The default workspace does not support PUT; set workspace policies with the CLI (`post-deploy.ps1`) |
| 8 | Enabling OTLP ingestion fails with `Failed to register resource provider 'Microsoft.Monitor'` | Run `az provider register -n Microsoft.Monitor --wait` first |
| 9 | Copilot CLI shows only "Authentication failed" for 403 | The CLI treats 401/403 uniformly as authentication failures, so the gateway's error message is not visible. In the demo, use `demo-allowlist.ps1` to show the raw message |
| 10 | Copilot CLI is very slow for interns | A single Copilot request uses 15k to 30k tokens, more than 5,000 TPM; the CLI **automatically honors Retry-After and retries after waiting**. To the developer this looks like "throttling", not "failure" |
| 10a | At 5,000 TPM, 3 requests of about 2,600 tokens each all succeeded | `tokenLimit` is a continuously refilling token bucket (capacity = TPM, refilled at TPM ÷ 60 per second): **before a request it only checks that the balance is greater than 0 and does not estimate the request's usage; after the response it deducts the actual usage, which can overdraw the balance**. Tested: a single 8,851-token request (more than the entire limit) returned 200, the next request got 429 with Retry-After 46 seconds ≈ overdraft of 3,851 ÷ 83/second. So whether 2 or 3 consecutive requests succeed depends on how much is refilled between requests |
| 11 | Occasional 503 on the first call to `/responses` | The CLI retried automatically and succeeded; it is intermittent and did not reproduce in repeated tests |
| 12 | The gateway has no `/models` | List the models manually in `providers.json` |
| 13 | Multi-line KQL with `az ... --analytics-query` returns no results on Windows | `az.cmd` truncates arguments at line breaks; join the KQL into a single line first |
| 14 | Content safety policy | The current CLI version (1.0.0b34) does not yet expose `set-content-safety`; waiting for alignment with API version `2026-11-01` |
| 15 | Code completion (inline completion) does not go through BYOK | BYOK covers only Chat / Agent; BYOK calls do not consume GitHub premium requests |

---

## 9. Security Recommendations (Production)

* Prefer **Entra ID + groups** for per-alias authorization and minimize shared API keys; set expiry times on API keys and rotate in stages using primary/secondary keys.
* Foundry can be set to `disableLocalAuth: true` so that only the gateway managed identity can access it.
* The gateway supports Private Link (preview), VNet integration (preview), and IP filtering.
* Credentials in `providers.json` are in plain text; do not commit them to the code repository.

---

## 10. Cost and Cleanup

* **Azure AI Gateway**: the first 10,000 requests per gateway per month are free; beyond that, $500/month (including 10 million requests), plus $20 per million requests over that. **Billing starts on 2027-01-01**.
* Application Insights / Log Analytics / Azure Monitor workspace are billed by data volume; model calls are billed by Foundry tokens.

Cleanup:

```powershell
az aigateway delete -g rg-aigw-copilot-demo -n aigw-copilot-demo --yes
az monitor app-insights component delete -g rg-aigw-copilot-demo -a aigw-copilot-demo-insights
az monitor log-analytics workspace delete -g rg-aigw-copilot-demo -n aigw-copilot-demo-logs --yes
Remove-Item "$HOME\.copilot-aigw-demo" -Recurse
# Or delete the entire resource group (this also deletes Foundry, so confirm first)
# az group delete -n rg-aigw-copilot-demo --yes
```

---

## References

* [What's new in Azure API Management at Microsoft Ignite 2026](https://techcommunity.microsoft.com/blog/integrationsonazureblog/whats-new-in-azure-api-management-at-microsoft-ignite-2026/4574194)
* [Azure AI Gateway is now generally available](https://techcommunity.microsoft.com/blog/integrationsonazureblog/azure-ai-gateway-is-now-generally-available-ship-faster-stay-in-control/4572644)
* [Azure AI Gateway portal and documentation](https://ai.gateway.azure.com/docs) · [Azure/aigateway (CLI, Skills, Labs)](https://github.com/Azure/aigateway)
* [Lab 24: Use the gateway's models and tools in GitHub Copilot](https://github.com/Azure/aigateway/tree/main/labs/24-github-copilot-byok) · [Lab 13: Monitoring](https://github.com/Azure/aigateway/tree/main/labs/13-monitoring)
* [Copilot CLI: Adding LLM models (BYOK)](https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/add-llm-models)
