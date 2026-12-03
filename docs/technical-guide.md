**English** | [简体中文](技术说明.md)

# Technical Guide: Concepts, Configuration and Parameters in the GitHub Copilot × Azure AI Gateway Demo

> This document explains every concept, configuration file field, script parameter and returned result involved in the Demo. It answers "what is this field for", "why is it configured this way" and "what exactly happens to a request".
>
> How this document relates to the others: the [Configuration Guide](./configuration-guide.md) covers "how to deploy", the [Demo Script](./demo-script.md) covers "how to present it live", and this document covers "why, and what each thing means".
>
> Conclusions marked **[Verified]** have been tested in this Demo environment; the rest come from official documentation, linked at the end.

---

## Table of Contents

1. [Big Picture: Which Roles a Request Passes Through](#1-big-picture-which-roles-a-request-passes-through)
2. [GitHub Copilot and BYOK](#2-github-copilot-and-byok)
3. [Copilot CLI providers.json Field by Field](#3-copilot-cli-providersjson-field-by-field)
4. [Azure AI Gateway Resource Model](#4-azure-ai-gateway-resource-model)
5. [Identity and Authentication: Three Credentials, Two Directions](#5-identity-and-authentication-three-credentials-two-directions)
6. [Governance Policies: Token Limits and Cost Limits](#6-governance-policies-token-limits-and-cost-limits)
7. [Runtime: Endpoints, Requests, Responses and Error Codes](#7-runtime-endpoints-requests-responses-and-error-codes)
8. [Observability: OpenTelemetry and Application Insights](#8-observability-opentelemetry-and-application-insights)
9. [Infrastructure Code: main.bicep and Parameters](#9-infrastructure-code-mainbicep-and-parameters)
10. [Scripts Explained One by One](#10-scripts-explained-one-by-one)
11. [Runtime Environment Concepts](#11-runtime-environment-concepts)
12. [Common Points of Confusion](#12-common-points-of-confusion)
13. [Glossary](#13-glossary)

---

## 1. Big Picture: Which Roles a Request Passes Through

```
┌──────────────────┐   ① Bearer credential + model=alias ┌──────────────────────┐   ③ Managed identity token ┌────────────────┐
│ GitHub Copilot   │ ─────────────────────────────▶ │  Azure AI Gateway    │ ──────────────────▶ │ Microsoft       │
│ CLI (dev machine)│                                 │  AuthN → AuthZ → Limit│                      │ Foundry model    │
│ providers.json   │ ◀───────────────────────────── │  → Budget → Route → Meter│ ◀──────────────────  │ deployments     │
└──────────────────┘   ⑤ Response (with estimated-cost header)└──────────┬───────────┘   ④ Model response   └────────────────┘
                                                                │ ② / ⑥ OpenTelemetry
                                                                ▼
                                                  Application Insights / Log Analytics
```

| Role | What it is in the Demo | What it knows | What it does not know |
|---|---|---|---|
| **Developer / Copilot CLI** | The agent program running on your machine | Gateway address, aliases, **its own** gateway credential | Foundry's address and keys |
| **Azure AI Gateway** | `aigw-copilot-demo` | Who is calling, what they may call, how much they used, how much they spent | Nothing (it is the governance hub) |
| **Microsoft Foundry** | Model deployments in `<your-foundry>` | Only sees "the gateway" calling | Who the real developer is |
| **Monitoring** | Application Insights + Log Analytics | Caller, model, status code, tokens and estimated cost of every request | Prompt content (not captured by default) |

In one sentence: **developers only deal with the gateway, and the gateway makes every decision on behalf of the enterprise.**

---

## 2. GitHub Copilot and BYOK

### 2.1 What Copilot CLI Is

GitHub Copilot CLI is the Copilot agent that runs in a terminal. It executes the agent loop **on your machine** (reading files, planning, calling tools, editing code, running commands), and every time a step needs "thinking", it sends a request to the model service. A single coding task typically produces 5 to 10 model calls.

### 2.2 What BYOK Is

BYOK (Bring Your Own Key) means having Copilot **use a model endpoint that you provide instead of GitHub-hosted models**. Copilot's agent capabilities stay the same; only the "brain" is swapped for the model you specify.

| Item | Description |
|---|---|
| Coverage | Chat and Agent. **Inline code completion does not use BYOK** and still uses GitHub-hosted models |
| Cost | Model costs are incurred in your own Azure subscription; **no GitHub premium requests are consumed** [Verified: CLI usage stats show `premiumRequestCost: 0`] |
| Model requirements | Must support **tool calling (function calling) and streaming**; a context window ≥ 128k is recommended |
| Integration options | Copilot CLI: `providers.json`; VS Code: Custom Endpoint; enterprise level: Custom models in GitHub Enterprise |

### 2.3 Why BYOK Should Go Through the Gateway

With BYOK you can enter Foundry's address and key directly (Option A), or the gateway's address and a gateway credential (Option B, this Demo). The developer experience is identical; all the differences are on the enterprise side: whether keys leak, whether you can set limits per team, whether you can do chargeback, and whether you can authorize per model. See [Configuration Guide 0.3](./configuration-guide.md).

---

## 3. Copilot CLI providers.json Field by Field

### 3.1 Where the File Lives and How the CLI Finds It

| Method | Description |
|---|---|
| Default location | `~/.copilot/providers.json` (Windows: `C:\Users\<you>\.copilot\providers.json`) |
| Environment variable `COPILOT_PROVIDERS_CONFIG` | Points to a different file. **This Demo uses it to point to `~/.copilot-aigw-demo/providers.json`**, so your everyday default configuration is not touched |
| Precedence | As soon as `providers.json` declares a provider or model, it **takes precedence over** the legacy `COPILOT_PROVIDER_*` environment variables |
| When it takes effect | Read when the CLI starts. Restart the CLI after editing the file |

> ⚠️ If `COPILOT_PROVIDERS_CONFIG` is not set, the CLI reads the default location, cannot find the Demo configuration, and reports `Provider model 'aigw-alpha/gpt-5.4' is not registered` [Verified]. After it runs, `setup-copilot-byok.ps1` prints the exact command line you need to execute.

### 3.2 Two Layers: providers and models

The file generated by `setup-copilot-byok.ps1` (credentials shown as placeholders):

```json
{
  "providers": [
    { "name": "aigw-alpha",  "type": "openai", "baseUrl": "https://<gateway>/default/models/openai/v1",
      "wireApi": "responses", "apiKey": "<team-alpha API Key>" },
    { "name": "aigw-intern", "type": "openai", "baseUrl": "https://<gateway>/default/models/openai/v1",
      "bearerToken": "<intern's Entra Token>" }
  ],
  "models": [
    { "id": "gpt-5.4",      "provider": "aigw-alpha",  "name": "GPT-5.4 · AI Gateway · Team Alpha" },
    { "id": "gpt-6-luna",   "provider": "aigw-alpha",  "name": "GPT-6 Luna · AI Gateway · Team Alpha" },
    { "id": "gpt-4.1-mini", "provider": "aigw-intern", "name": "GPT-4.1 mini · AI Gateway · Team Intern" },
    { "id": "gpt-5.4",      "provider": "aigw-intern", "name": "GPT-5.4 · AI Gateway · Team Intern (not allowed)" },
    { "id": "gpt-6-luna",   "provider": "aigw-intern", "name": "GPT-6 Luna · AI Gateway · Team Intern (not allowed)" }
  ]
}
```

You can think of it like this:

| Part | Analogy | Meaning |
|---|---|---|
| `providers` | **SIM card** | A "connection": where to go (address), as whom (credential), using which protocol |
| `models` | **Contact list** | Which models can be selected, which SIM card each model uses, and what it is called in the menu |
| `--model aigw-alpha/gpt-5.4` | **Tapping a contact in the contact list** | Numbers not in the contact list cannot be dialed |

### 3.3 providers[] Fields

| Field | Value in the Demo | Meaning |
|---|---|---|
| `name` | `aigw-alpha` / `aigw-intern` | Name of the connection, unique on this machine, must not contain `/`. Only used locally for reference and **never sent to the gateway** |
| `type` | `openai` | Protocol type. The gateway exposes an **OpenAI-compatible** interface, so use `openai`. **Do not** use `azure` (that is the format for connecting directly to an Azure OpenAI resource, with a different URL layout) |
| `baseUrl` | `https://<gateway-host>/default/models/openai/v1` | API root address. The CLI appends `/chat/completions` or `/responses`. `/default` is the gateway's default workspace, and `/models/openai/v1` means "model request, OpenAI format, version v1" |
| `wireApi` | `responses` (Alpha); omitted, i.e. `completions` (Intern) | Wire protocol: `completions` = Chat Completions API (`POST /chat/completions`), `responses` = Responses API (`POST /responses`). Copilot recommends Responses for GPT-5 and later models. The gateway supports both [Verified] |
| `apiKey` | Team Alpha's gateway API Key | Static key, sent by the CLI as `Authorization: Bearer <key>` |
| `bearerToken` | The intern's Entra Token | Static bearer token (without the `Bearer ` prefix). **Takes precedence over `apiKey` when both are set**. It is **not refreshed automatically**; regenerate the file after it expires |
| `headers` (unused) | | Extra HTTP headers |
| `azure.apiVersion` (unused) | | Only meaningful with `type: azure` |

> The `baseUrl` of the two providers is **exactly the same**; the only difference is the credential. So **switching provider = switching identity**, and the gateway sees different callers.

### 3.4 models[] Fields

| Field | Value in the Demo | Meaning |
|---|---|---|
| `id` | `gpt-5.4`, etc. | Local identifier of the model, unique within a provider. **When `wireModel` is not set, it is the `model` field sent to the gateway**, so it must equal the **alias** on the gateway (`aliasName`) |
| `provider` | `aigw-alpha`, etc. | Must equal one of the `providers[].name` values |
| `name` | `GPT-5.4 · AI Gateway · Team Alpha` | Name shown in the `/model` selection menu, display only |
| `wireModel` (unused) | | The model name actually sent to the server. Used when the local `id` differs from the gateway alias |
| `modelId` (unused) | | Tells the CLI "which known model this really is", so it applies the matching system prompt, tool-calling style and context defaults |
| `maxPromptTokens` / `maxOutputTokens` / `maxContextWindowTokens` (unused) | | Token limits. Unknown models default to 128,000 input tokens |
| `capabilities` (unused) | | Declares model capabilities (vision, reasoning, etc.) |

**Why does this Demo not need `wireModel` / `modelId`?** Because the gateway aliases use the models' common names directly (`gpt-5.4`, `gpt-6-luna`). The CLI recognizes these names and applies the correct defaults automatically. If an alias had a custom name like `team-coder`, you would need `wireModel: "team-coder"` plus `modelId: "gpt-5.4"`.

### 3.5 How the `--model` Argument Is Resolved

```
copilot --model aigw-intern/gpt-5.4
                └────┬────┘ └──┬──┘
                provider name  models[].id
```

1. The CLI looks in `models` for the entry with `provider == "aigw-intern"` and `id == "gpt-5.4"`. **If none is found, it errors locally and the request is never sent**. [Verified: `aigw-alpha/gpt-4.1-mini` is not registered in `models` and reports `is not registered`, even though the connection exists and the gateway has this model]
2. Once found, it sends the request using the address, protocol and credential of the `aigw-intern` provider.
3. The `model` field in the request body contains only `gpt-5.4` (or `wireModel`). **The `aigw-intern/` prefix is only used locally to select the connection and is never sent to the gateway.**

So `--model` is the **lookup key**, not the definition; `models` is the table. The key must include both provider and id because the same id may be registered under several providers (in this Demo, `gpt-5.4` is registered under both Alpha and Intern).

### 3.6 Why Both Teams Are in One File

**This is a simplification for the demo.** One machine has to play two teams; with both in one file, switching identity live only requires changing the `--model` prefix, without toggling environment variables back and forth.

**In a real environment, each developer has only their own provider**: a Team Alpha member's file contains only `aigw-alpha`; the intern's file contains only their own Entra identity and they cannot obtain Alpha's key.

### 3.7 "Registered" Does Not Mean "Allowed"

`aigw-intern/gpt-5.4` is registered in `models`, but calling it returns 403. **Local configuration only decides "which credential to ask with"; whether the call is allowed is decided by the gateway.** That is exactly what the Demo is meant to show: governance lives on the server side, and no client configuration can bypass it.

### 3.8 Other Common CLI Arguments

| Argument | Meaning |
|---|---|
| `-p, --prompt "<text>"` | Non-interactive mode: run one task and exit |
| `--allow-all-tools` | Automatically approve all tool calls (read/write files, run commands). Required in non-interactive mode, otherwise tool requests are denied |
| `--model <provider>/<id>` | Select a model, see 3.5 |
| `--no-color` | Disable colored output (used when recording logs) |
| `--disable-mcp-server <name>` | Disable a specific MCP server for this run |
| `--usage-output-file <file>` | Write usage statistics JSON (tokens, premium requests, etc.) on exit |
| `/model` (inside interactive mode) | Open the model selection menu, showing `models[].name` |
| `copilot mcp disable / enable <name>` | Persistently disable or re-enable an MCP server |

### 3.9 How the CLI Reacts to Gateway Status Codes [Verified]

| Gateway returns | CLI shows | Notes |
|---|---|---|
| 401 / 403 | `Authentication failed with provider ... (HTTP 403)` | The CLI treats both as authentication failure and **does not show the gateway's error reason**, so the Demo uses scripts to show the raw response |
| 429 + `Retry-After` | No error, just slower | The CLI automatically waits Retry-After seconds and retries; logs show `http_status:429, retry_after_ms` |
| 503 and other transient errors | `Request failed due to a transient API error. Retrying...` | Automatic retry |

---

## 4. Azure AI Gateway Resource Model

### 4.1 Its Relationship to APIM

Azure AI Gateway became GA at Ignite 2026 (2026-11-17) as a **standalone Azure service**, with resource type `Microsoft.ApiManagement/aigateways`. The namespace contains ApiManagement, but it is **not an APIM instance**, and you do not need to create APIM first. See [Configuration Guide 0.2](./configuration-guide.md).

### 4.2 Resource Hierarchy

```
aigateways/aigw-copilot-demo                 The gateway itself (SKU Standard, system-assigned managed identity)
├─ apiKeys/master                                  Key generated automatically when the gateway is created (not used by the Demo)
├─ apiKeys/team-alpha                              Runtime API Key (team credential)
├─ telemetryExporters/appinsights                  Telemetry exporter
└─ workspaces/default                              Default workspace (created implicitly, cannot be PUT)
   ├─ policies: [costLimit]                        Workspace-level policies (apply to all models)
   ├─ modelProviders/<your-foundry>    Model provider: connects one Foundry account
   │  ├─ models/gpt-5.4                            Model registration: points to one Foundry deployment
   │  ├─ models/gpt-4.1-mini
   │  └─ models/gpt-6-luna
   ├─ aliases/gpt-5-4        (aliasName gpt-5.4)        Alias: the name clients call
   ├─ aliases/gpt-4-1-mini   (aliasName gpt-4.1-mini)   + policy tokenLimit 5,000/minute
   └─ aliases/gpt-6-luna     (aliasName gpt-6-luna)
```

| Concept | What it is | Value in this Demo |
|---|---|---|
| **Gateway** | A managed entry point with its own runtime domain | `aigw-copilot-demo`, domain `<gateway-host>` |
| **Workspace** | A configuration container inside the gateway. Currently only `default` exists; it is created automatically by the service and **does not support PUT**, so workspace-level policies can only be set with `az aigateway policy` [Verified: a Bicep PUT returns MethodNotAllowed] | `default` |
| **Model provider (modelProvider)** | A backend connection: the backend address plus how the gateway authenticates to the backend | Points to the Foundry account, authenticating with managed identity (resource `https://cognitiveservices.azure.com/`) |
| **Model** | A specific backend model under a provider, corresponding to one **deployment** in Foundry | `deployment.resourceId` points to the Foundry deployment; `supportedEndpoints` declares the supported interfaces |
| **Alias** | **The only name clients can see and use**. One alias can point to 1 to 30 backend models | Three aliases, each pointing to one model |
| **API Key (apiKey)** | A runtime key issued by the gateway, with primary and secondary values | `team-alpha` |

### 4.3 The Difference Between Model and Alias

This is the most commonly confused point:

| | Model | Alias |
|---|---|---|
| Audience | Gateway internals | Clients |
| Purpose | Describes "where the backend is" | Describes "what name clients use, and which backends it routes to" |
| Can clients call it directly | **No** | Yes, the `model` in the request is the alias |
| Policies it can carry | tokenLimit, costLimit, etc. | tokenLimit, costLimit, etc.; **the RBAC authorization scope is also the alias** |

Why the extra alias layer: client code hard-codes the alias, while the backend can be changed at any time (new version, new region, new vendor) without changing the client.

### 4.4 An Alias Has Two Names: Resource Name and aliasName

| Field | Example | Purpose |
|---|---|---|
| Resource name (ARM name, `az ... -n`) | `gpt-5-4` | Last segment of the resource ID; used by RBAC authorization scopes and CLI management commands |
| `aliasName` (CLI argument `--routing-name`) | `gpt-5.4` | **The `model` value in client requests** |

In this Demo, resource names use the hyphenated form and `aliasName` uses the model's common name. When authorizing, the scope uses the resource name, for example `.../workspaces/default/aliases/gpt-4-1-mini`; when calling, use the `aliasName`, for example `"model": "gpt-4.1-mini"`.

### 4.5 The Alias Backend Pool: priority and weight

```json
"backendModels": [ { "resourceId": "<model resource ID>", "priority": 0, "weight": 100 } ]
```

| Field | Range | Meaning |
|---|---|---|
| `priority` | 0 to 100, lower is preferred | The highest-priority tier is used first; the next tier is used only when it is unavailable (failover) |
| `weight` | 1 to 100 | Traffic is distributed by weight within the same priority (load balancing, canary) |

In this Demo each alias has only one backend, so it is always `priority 0, weight 100`. The `azure.ai_gateway.routing.*` fields in telemetry record which backend was actually selected for each request.

### 4.6 `supportedEndpoints`

Declares the interfaces the model supports; in this Demo, `/openai/v1/chat/completions` and `/openai/v1/responses`. The path the client calls must be in this list, otherwise the gateway will not forward it.

---

## 5. Identity and Authentication: Three Credentials, Two Directions

### 5.1 Two Directions

| Direction | Who proves identity | Using what | This Demo |
|---|---|---|---|
| **Inbound**: caller → gateway | Developer / Copilot | Gateway API Key **or** Entra ID Token | Alpha uses a key, Intern uses Entra |
| **Outbound**: gateway → Foundry | The gateway itself | The gateway's **system-assigned managed identity** | Role Foundry User |

The two directions are completely independent: developers never get the outbound credential, so there are **zero Foundry keys on the client**.

### 5.2 Gateway API Key

| Property | Description |
|---|---|
| How to send | `Authorization: Bearer <key>` (officially recommended). [Verified: the `api-key: <key>` header is also accepted] |
| Scope | **Valid for the entire gateway; cannot be restricted to a specific alias**. This is why per-model authorization requires Entra |
| Primary / secondary values | `primaryKey` and `secondaryKey` share state and expiration, and count as **the same caller** in counters |
| Rotation | First `regenerate` the unused value; once clients have switched, rotate the other one, for zero downtime |
| Suspension | `az aigateway api-key update --state suspended`, takes effect immediately |
| Expiration | Can be set with `--expiration-date` |
| `master` key | Generated automatically when the gateway is created. Not used by the Demo; `get-team-keys.ps1` skips it |
| Resource ID format | `.../aigateways/<gateway>/apiKeys/<name>`, **without `/workspaces/default`** [Verified: getting this wrong in a cost limit override fails validation] |

### 5.3 Entra ID Token

| Item | Value |
|---|---|
| How to obtain | `az account get-access-token --resource https://ai.gateway.azure.com` |
| Scope | Delegated (user) scenario `https://ai.gateway.azure.com/Data.All`; workload scenario `https://ai.gateway.azure.com/.default` |
| Token contents [Verified] | `scp = Data.All`, `aud` is the gateway application ID, `oid` = user object ID, `tid` = tenant ID |
| Lifetime [Verified] | About 60 to 90 minutes; about 70 minutes was observed in this environment. `az` may return a cached token with less remaining time |
| In Copilot | Written to `bearerToken` and **not refreshed automatically**, so rerun `setup-copilot-byok.ps1` before demoing; the script prints the expiration time |

### 5.4 RBAC Roles

| Role | Role ID | Granted to | Scope | Purpose |
|---|---|---|---|---|
| **AI Gateway Models User** | `a6b68e3d-a1f0-4c60-8678-237c050cf4ea` | Caller (person or app) | A specific **alias**, or the whole workspace / gateway | Allows calling models |
| AI Gateway Tools User | `dce03f8d-857f-4e40-a90d-67770fa6ecd2` | Caller | MCP ToolServer or workspace | Allows calling tools (not used in this Demo) |
| AI Gateway User | `caad7a21-134e-43f4-a550-c5ffc17e051c` | Caller | Gateway or workspace | Models plus tools |
| **Foundry User** | `53ca6127-db72-4b80-b1b0-d745d6d5456d` | **Gateway managed identity** | Foundry account | Gateway calls Foundry models |
| **Monitoring Metrics Publisher** | `3913510d-42f4-4e42-8a64-420c390055eb` | **Gateway managed identity** | Data collection rule (DCR) | Gateway publishes telemetry |

Key points:

* **Subscription Owner does not include data-plane permissions**. [Verified: an Owner account got 403 from the gateway before Models User was granted]
* "Per-model authorization" simply means granting Models User on a **single alias**. In this Demo the intern only has the role on `aliases/gpt-4-1-mini`, so calling `gpt-5.4` and `gpt-6-luna` returns 403.
* The alias resource path is `.../workspaces/default/aliases/<resource-name>`. If you grant on the wrong path (for example `modelAliases`), `az role assignment create` still "succeeds" but has no effect [Verified].
* Role assignments take a few minutes to take effect.

### 5.5 Gateway Managed Identity

The gateway enables a system-assigned managed identity at creation (`identity.type: SystemAssigned`), which has its own `principalId`. The model provider's `authentication.managedIdentity.resource` specifies which resource the gateway requests a token for from Entra (for Foundry, `https://cognitiveservices.azure.com/`).

---

## 6. Governance Policies: Token Limits and Cost Limits

### 6.1 Where Policies Can Be Attached

| Location | Supported policy types | This Demo |
|---|---|---|
| Workspace (applies to all models) | `tokenLimit`, `costLimit`, `requestRateLimit`, `ipFilter` | `costLimit` |
| Model | Same as above | None |
| Alias | Same as above | `tokenLimit` on `gpt-4.1-mini` |
| MCP ToolServer | `requestRateLimit`, `ipFilter`, `toolThreatProtection`, `agentHooks` | Not used |

### 6.2 Common Fields

| Field | Values | Meaning |
|---|---|---|
| `type` | `tokenLimit` / `costLimit` / ... | Policy type |
| `scope` | `workspace` / `resource` | `workspace` for workspace-level policies; `resource` when attached to an alias or model |
| `counterKey` | `["identity"]` / `["ipAddress"]` / `["identity","ipAddress"]` / `[]` | **How counters are partitioned**. `identity` = one counter per API Key or per Entra identity; `[]` = a single counter shared by all callers |

> `counterKey: ["identity"]` means "per caller", not "per team": two Entra users in the same team get two counters. To share a quota across a team, have the team share one API Key, or use override rules in the cost limit.

### 6.3 Token Limit (tokenLimit)

Configuration in this Demo:

```json
{ "type": "tokenLimit", "scope": "resource", "count": 5000, "period": "minute", "counterKey": ["identity"] }
```

| Field | Meaning |
|---|---|
| `count` | Number of tokens allowed per period |
| `period` | `minute` / `hour` / `day` |

**How it counts** [Verified]: a continuously refilling **token bucket**, not "reset to zero every minute".

* Bucket capacity = `count` (5,000), refilled at `count ÷ 60` ≈ 83 per second.
* When a request arrives, it **only checks whether the balance is greater than 0; it does not estimate how much this request will use**.
* After the response completes, the **actual usage** is deducted, and **the balance may go negative**.
* When the balance is negative it returns **429**, and `Retry-After` is the number of seconds needed to pay off the overdraft.

Therefore:

* A single 8,851-token request (larger than the whole limit) still goes through, and subsequent requests must wait about 46 seconds (≈ 3,851 ÷ 83).
* Three consecutive requests of about 2,600 tokens each usually all succeed: after the 2nd the balance is slightly negative, and about 2 seconds of refill brings it back above zero.
* The long-term average will not exceed `count` per minute, and **in-flight requests are never interrupted**. Combine it with a cost limit when you need a hard cap.
* `tokenLimit` **does not support per-API-Key overrides**; if different callers need different TPM, they must use different aliases or models.

### 6.4 Cost Limit (costLimit)

Configuration in this Demo (set by `post-deploy.ps1`):

```json
{
  "type": "costLimit", "id": "team-monthly-budget", "scope": "workspace",
  "amount": 100, "period": "month", "counterKey": ["identity"],
  "overrides": [
    { "apiKeyResourceId": ".../aigateways/aigw-copilot-demo/apiKeys/team-alpha", "amount": 500 },
    { "claims": { "tid": "<tenant ID>", "oid": "<intern Object ID>" }, "amount": 20 }
  ]
}
```

| Field | Meaning |
|---|---|
| `id` | Policy identifier. **Changing `id` resets the accumulated spend**, so keep it unchanged when updating |
| `amount` | Default budget (USD), accumulated separately per caller |
| `period` | `hour` / `day` / `week` / `month` / `year`, based on UTC calendar periods |
| `overrides` | Per-caller budget overrides; **the first match wins**. Only usable with `counterKey: ["identity"]` |
| `overrides[].apiKeyResourceId` | Matches a specific API Key |
| `overrides[].claims` | Matches claims in the Entra token, usually `tid` plus `oid` |

* Cost is calculated as an **estimate** (observed tokens × public prices); it is not a hard cap on the Azure bill.
* Once the budget is reached, the gateway rejects new requests from that caller until the next period.

### 6.5 Governance Matrix in This Demo

| | gpt-5.4 | gpt-6-luna | gpt-4.1-mini | Monthly budget |
|---|---|---|---|---|
| Team Alpha (API Key) | ✅ No rate limit | ✅ No rate limit | ✅ 5,000 TPM | $500 |
| Team Intern (Entra) | ⛔ 403 | ⛔ 403 | ✅ 5,000 TPM | $20 |
| No credential | 401 | 401 | 401 | |
| Other callers | Depends on authorization | | | $100 |

---

## 7. Runtime: Endpoints, Requests, Responses and Error Codes

### 7.1 Anatomy of the Endpoint

```
https://<gateway-host> / default / models / openai / v1 / chat/completions
└────────────────── Gateway runtime domain ─────────────────────┘ └Workspace┘ └Category┘ └Format┘ └Version┘ └── Operation ──┘
```

| Segment | Meaning |
|---|---|
| Runtime domain | Obtained with `az aigateway show --query properties.frontend.defaultHostname` |
| `default` | Workspace |
| `models` | Model requests (tool requests use `toolservers/<name>/mcp`) |
| `openai/v1` | OpenAI-compatible format v1 (there is also the Anthropic format `anthropic/v1/messages`) |
| Operation | `chat/completions` or `responses` |

### 7.2 Requests

* Chat Completions: `{"model": "<alias>", "messages": [...]}`
* Responses: `{"model": "<alias>", "input": "..."}`
* Request header: `Authorization: Bearer <API Key or Entra Token>`
* **The gateway does not provide `GET /models`** [Verified: it returns 400 "A model alias is required in the request body."], so Copilot needs models registered manually in `providers.json`.

### 7.3 Response Headers [Verified]

| Response header | Meaning |
|---|---|
| `x-cost-per-month-consumed` | Cost estimated by the gateway (USD). In testing, each response returned the estimated cost of that request; rejected requests return 0 |
| `Retry-After` | Returned with 429: the number of seconds to wait |
| `x-ratelimit-*` | Rate limit information from the Foundry deployment itself, not from gateway policies |
| `x-ms-served-model` | The model version actually served by Foundry |

### 7.4 Error Codes [Verified]

| Status code | Message returned by the gateway | Cause |
|---|---|---|
| 401 | `Unauthorized. Missing or invalid Entra ID token, or missing Data.All scope.` | No credential, invalid credential, or expired token |
| 403 | `Access denied. You do not have permission to access the requested resource. Ask an administrator to grant the required Azure role.` | The Entra identity has no role on that alias |
| 429 | `Token limit is exceeded. Try again in N seconds.` | Token limit overdrawn |
| 400 | `A model alias is required in the request body.` | No `model` in the request (for example `GET /models`) |
| 503 | | Intermittent backend error; Copilot retries automatically |

---

## 8. Observability: OpenTelemetry and Application Insights

### 8.1 Data Pipeline

```
Gateway ──OTLP (managed identity auth)──▶ Data Collection Endpoint (DCE) / Data Collection Rule (DCR) ──▶ Log Analytics (OTelLogs, OTelSpans)
                                                                         └─▶ Azure Monitor workspace (metrics)
```

| Concept | Description |
|---|---|
| **OpenTelemetry / OTLP** | An open telemetry standard and transport protocol. The gateway exports three signals separately: metrics, logs and traces |
| **Telemetry exporter (telemetryExporter)** | Configuration on the gateway specifying which OTLP address each of the three signals is sent to, and which identity is used to authenticate |
| **`AzureMonitorWorkspaceIngestionMode: Enabled`** | An Application Insights property. When enabled, Azure creates a managed resource group (containing the DCR and an Azure Monitor workspace) and generates the OTLP addresses. **`Microsoft.Monitor` must be registered first** |
| **DCR (Data Collection Rule)** | The rule that receives OTLP data; the gateway managed identity needs the Monitoring Metrics Publisher role on it |
| `payloadCapture: false` | Request and response bodies (prompt content) are not captured |
| `telemetry.attributes` | Writes claims from the Entra token (`tid`, `oid`, `appid`, `azp`) into telemetry, for per-person attribution |

### 8.2 Why Deployment Has Two Steps

The exporter needs the OTLP addresses, which are generated asynchronously only after Application Insights ingestion is enabled; a role must also be granted on the DCR in the managed resource group first. Bicep cannot wait for this, and cannot deploy into the locked managed resource group. So `main.bicep` only creates Application Insights, and `connect-telemetry.ps1` waits for the addresses, grants the role and creates the exporter. Official Lab 13 uses the same two-step approach.

### 8.3 Key Fields in Logs (OTelLogs.Attributes) [Verified]

| Field | Meaning |
|---|---|
| `azure.ai_gateway.api_key_id` | Key name of an API Key caller (for example `team-alpha`) |
| `azure.ai_gateway.identity.claims.oid` / `.tid` | Object ID and tenant ID of an Entra caller |
| `gen_ai.request.model` / `gen_ai.response.model` | Requested alias / model actually returned |
| `http.response.status_code` | Status code |
| `azure.ai_gateway.client.token.cost` | Estimated cost of the request |
| `azure.ai_gateway.currency` | Currency (USD) |
| `azure.ai_gateway.routing.backend`, `.priority`, `.weight`, `.attempt`, `.circuit.state` | Routing decision |
| `azure.ai_gateway.request.stream` | Whether the request was streamed |

In traces (OTelSpans), each request has one root span with child spans such as `inbound`, `backend`, `policy tokenLimit`, `policy costLimit` and `chat <model>`, so you can see how each policy executed.

### 8.4 Portal Monitoring and show-usage.ps1

* The portal [ai.gateway.azure.com](https://ai.gateway.azure.com) → Monitoring reads the data above and provides five views: Overview, Models, Tools, Policies and Traces.
* `show-usage.ps1` queries `OTelLogs` directly with KQL and summarizes request count, 403s, 429s and estimated cost by "team × model".

---

## 9. Infrastructure Code: main.bicep and Parameters

### 9.1 main.bicep Parameters

| Parameter | Type | Value in this Demo | Meaning |
|---|---|---|---|
| `location` | string | Region of the resource group | Deployment region; must be a region supported by Azure AI Gateway |
| `gatewayName` | string | `aigw-copilot-demo` | Gateway name; App Insights and Log Analytics are named with it as a prefix |
| `foundryAccountName` | string | `<your-foundry>` | Existing Foundry account, must be in the same resource group; its deployments must already exist |
| `models` | array | See below | Models to publish |
| `apiKeyTeams` | array | `team-alpha` | Teams that use API Keys |
| `entraTeams` | array | `team-intern` | Teams that use Entra |
| `defaultMonthlyBudgetUsd` | int | 100 | Default monthly budget |

Each item in `models[]`:

| Field | Example | Meaning |
|---|---|---|
| `deployment` | `gpt-4.1-mini` | Foundry deployment name; also used as the gateway model name and the alias `aliasName` |
| `version` | `2025-04-14` | Model version, written to the gateway model's `deployment.modelVersion` |
| `aliasResource` | `gpt-4-1-mini` | Resource name of the alias (used as the authorization scope) |
| `tokensPerMinute` | `5000` | Per-caller TPM on the alias; `0` means no limit |

`apiKeyTeams[]`: `name` (key name), `displayName`, `monthlyBudgetUsd` (budget override).

`entraTeams[]` (set in `main.bicepparam`):

| Field | Example | Meaning |
|---|---|---|
| `principalId` | Object ID of the current user | The Entra user, group or service principal being authorized |
| `principalType` | `User` / `Group` / `ServicePrincipal` | Principal type |
| `allowedAliases` | `['gpt-4-1-mini']` | **Models User is granted only on these aliases**, i.e. a per-model allowlist |
| `monthlyBudgetUsd` | 20 | Budget override (matched on `tid` plus `oid`) |

### 9.2 Outputs

| Output | Purpose |
|---|---|
| `copilotBaseUrl` | Copilot's `baseUrl` |
| `costLimitOverrides`, `defaultMonthlyBudgetUsd` | Used by `post-deploy.ps1` to set the workspace cost limit |

### 9.3 How to Make Common Changes

| Need | Where to change |
|---|---|
| Add a model | Add an item to `models` and redeploy (the Foundry deployment must already exist). `gpt-6-luna` in this Demo was added this way |
| Let an Entra team use a model | Add the alias resource name to that team's `allowedAliases` |
| Adjust a model's TPM | Change `tokensPerMinute` |
| Adjust budgets | Change `monthlyBudgetUsd` / `defaultMonthlyBudgetUsd`, then run `post-deploy.ps1` |
| Add an API Key team | Add an item to `apiKeyTeams`. Note: **a new key can call all aliases** |

---

## 10. Scripts Explained One by One

All scripts require **PowerShell 7** (first line `#Requires -Version 7.0`). Apart from `deploy.ps1`, no script needs arguments: they determine the gateway from the `-ResourceGroup`/`-GatewayName` parameters, then the environment variables `AIGW_RESOURCE_GROUP`/`AIGW_GATEWAY_NAME`, then `~/.copilot-aigw-demo/settings.json`, in that order.

| Script | Parameters | What it does | When to use |
|---|---|---|---|
| `deploy.ps1` | `-ResourceGroup`, `-FoundryAccountName` (required), `-GatewayName` (default `aigw-copilot-demo`), `-InternObjectId` (default: current user), `-ValidateOnly` | Checks the environment, deploys Bicep, writes `settings.json`, then calls `post-deploy.ps1` | First deployment or after changing Bicep |
| `post-deploy.ps1` | `-ResourceGroup`, `-DeploymentName` (default `aigw-copilot-standalone`) | Reads Bicep outputs, sets the workspace cost limit, then calls `connect-telemetry.ps1` | Called by deploy |
| `connect-telemetry.ps1` | | Waits for the OTLP addresses, grants the DCR role, creates or updates the exporter (retries automatically during role propagation) | Called by post-deploy |
| `get-team-keys.ps1` | | Reads the primary key of every API Key except `master` | Called by other scripts |
| `setup-copilot-byok.ps1` | `-OutDir` (default `~/.copilot-aigw-demo`) | Generates `providers.json`: Alpha uses the API Key, Intern uses the signed-in user's Entra token; prints the token expiration time | Before every demo (tokens expire) |
| `test-gateway.ps1` | | Four smoke tests: Alpha→gpt-5.4 200, Intern→gpt-5.4 403, Intern→gpt-4.1-mini 200, no credential 401 | Before the demo |
| `demo-allowlist.ps1` | | Scenario 2: lists the intern's role on each alias, then calls gpt-5.4 and gpt-4.1-mini | Live |
| `demo-429.ps1` | `-Requests` (default 5) | Scenario 3: calls gpt-4.1-mini repeatedly with requests of about 2,600 tokens, showing 200 followed by 429 | Live |
| `show-usage.ps1` | `-Since` (default `24h`), `-OutJson` | Scenario 4: KQL summary of requests, 403s, 429s and estimated cost by team × model | Live |
| `reset-demo-app.ps1` | | Restores `demo-app` to contain only the initial `pricing.py` | Before each run of Scenario 1 |
| `_common.ps1` | | Shared functions: call the ARM and Log Analytics REST APIs directly, 4 to 6 times faster than `az` commands | Referenced by other scripts |

---

## 11. Runtime Environment Concepts

| Concept | Description |
|---|---|
| **PowerShell 7 vs Windows PowerShell 5.1** | Two different programs. `pwsh` is 7; "Windows PowerShell" is 5.1. The scripts use parameters only available in 7 (such as `-SkipHttpErrorCheck`), and running them in 5.1 reports a wrong-version error |
| **Which program the `copilot` command resolves to** | Check with `(Get-Command copilot).Source`. If an old or broken npm version comes first on PATH, you may see an error like "the term node.exe is not recognized as...". Uninstall the old version or adjust PATH |
| **MCP server warnings** | When other MCP servers configured in `~/.copilot` cannot be reached, the CLI prints warnings at startup; these are unrelated to this Demo. Temporarily disable them with `copilot mcp disable <name>` and restore later with `enable` |
| **`az aigateway` extension** | Requires Azure CLI ≥ 2.75. Default management API version `2026-11-01` |
| **`az.cmd` pitfalls** | Line breaks in arguments are truncated (multi-line KQL must be merged into one line), and `{}` and `&&` in JMESPath may be interpreted by cmd |
| **`demo-app` directory** | Scenario 1 must be run inside `demo-app`, otherwise Copilot may write test files to the project root |

---

## 12. Common Points of Confusion

**Q1: Both teams are in one `providers.json` file. Why does changing the `--model` prefix switch identity?**
The prefix selects the provider, and the provider determines which credential is used. The two providers have the same address but different credentials, and the gateway uses that to identify different callers. See 3.5 and 3.6.

**Q2: `--model` already specifies the provider and model. What is the `models` field for?**
`--model` is just the key for looking up the `models` table; an unregistered combination fails locally with `is not registered`. `models` also provides the menu display name and per-model settings such as `wireModel`, `modelId` and token limits, and it compensates for the gateway not having a `/models` endpoint. See 3.4 and 3.5.

**Q3: Which model name do I actually use? The Foundry deployment name, the gateway model name, or the alias?**
Clients only use the **alias's `aliasName`**. This Demo gives all three the same name, so they look identical. See 4.3 and 4.4.

**Q4: Why does Team Alpha use an API Key while Team Intern uses Entra?**
An API Key is valid for the whole gateway and cannot be restricted per model; to demonstrate "the intern can only use gpt-4.1-mini", per-alias authorization with Entra roles is the only option. Entra is recommended for everything in production.

**Q5: `gpt-6-luna` is described as "Team Alpha only". What enforces that?**
Alpha's API Key can call all aliases; the intern has no role on that alias. But if any API Key is added in the future, it can also call `gpt-6-luna`. Strict per-model restriction requires Alpha to switch to Entra as well.

**Q6: The limit is 5,000 TPM, so why did 3 consecutive requests of about 2,600 tokens each all succeed?**
The token bucket allows overdraft, and before a request it only checks whether the balance is positive. See 6.3.

**Q7: I am a subscription Owner. Why do I get 403 when calling the gateway?**
Owner only has management-plane permissions; calling models requires the data-plane role AI Gateway Models User. See 5.4.

**Q8: Copilot shows "Authentication failed (HTTP 403)". Is my credential wrong?**
Not necessarily. The CLI shows the same message for 401 and 403. A 403 usually means "no role on that alias"; use `demo-allowlist.ps1` or call the gateway directly to see the raw message. See 3.9.

**Q9: The intern's calls start failing after a while?**
The Entra token expires after about 70 minutes and `bearerToken` is not refreshed automatically. Rerun `setup-copilot-byok.ps1`.

**Q10: So where is the Foundry key?**
Nowhere. The gateway accesses Foundry with a managed identity; neither developers nor configuration files hold a Foundry key. Foundry can even have local key authentication disabled.

**Q11: Is the estimated cost accurate?**
It is the observed token count multiplied by public prices, suitable for viewing trends and allocating costs; Azure Cost Management is the source of truth for the actual bill.

**Q12: Does the gateway store prompt content?**
Not by default (`payloadCapture: false`); it only exports metadata, tokens and cost.

---

## 13. Glossary

| Term | Explanation |
|---|---|
| BYOK | Bring Your Own Key: lets Copilot use your own model endpoint |
| Provider (Copilot) | A connection in `providers.json`: address plus credential plus protocol |
| Provider (gateway, modelProvider) | A backend connection in the gateway, for example a Foundry account |
| Deployment | A callable model instance in Foundry, with a name, version, SKU and capacity |
| Model (gateway model) | The gateway's registration of a backend deployment |
| Alias | The model name clients use when calling; can map to multiple backends |
| aliasName / routing name | The external name of an alias, i.e. the `model` in requests |
| Workspace | A configuration container inside the gateway; currently `default` |
| API Key | A runtime key issued by the gateway, valid for the whole gateway |
| Entra ID | Microsoft's identity platform; `oid` in the token is the user object ID and `tid` is the tenant ID |
| Managed Identity | An Azure resource's own identity, requiring no stored secrets |
| RBAC | Role-based access control: assigning a role to a principal at a given scope |
| Data plane / management plane | Data plane = calling models; management plane = creating and configuring resources. Their permissions are separate |
| TPM | Tokens Per Minute |
| Token bucket | A counter that continuously refills at a fixed rate, allowing short bursts and overdraft |
| counterKey | The dimension by which limit counters are partitioned |
| Chat Completions / Responses | OpenAI's two conversational API formats |
| OTLP | The OpenTelemetry transport protocol |
| DCR / DCE | Data Collection Rule / Data Collection Endpoint, the ingestion entry points of Azure Monitor |
| KQL | Kusto Query Language, used to query Log Analytics |
| Chargeback | Allocating costs to teams based on actual usage |

---

## References

* [Copilot CLI: Adding LLM models (BYOK)](https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/add-llm-models)
* [Copilot CLI configuration directory reference: providers.json fields](https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-config-dir-reference)
* [Azure AI Gateway portal and documentation](https://ai.gateway.azure.com/docs) · [Azure/aigateway (CLI, Skills, Labs)](https://github.com/Azure/aigateway)
* [Lab 24: GitHub Copilot BYOK](https://github.com/Azure/aigateway/tree/main/labs/24-github-copilot-byok) · [Lab 13: Monitoring](https://github.com/Azure/aigateway/tree/main/labs/13-monitoring)
* [Azure AI Gateway is now generally available](https://techcommunity.microsoft.com/blog/integrationsonazureblog/azure-ai-gateway-is-now-generally-available-ship-faster-stay-in-control/4572644)
