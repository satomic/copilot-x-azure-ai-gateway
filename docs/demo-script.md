**English** | [简体中文](演示脚本.md)

# Demo Script: GitHub Copilot × Azure AI Gateway

> Developers use Copilot as usual, while the platform team uses **Azure AI Gateway** (generally available as of Microsoft Ignite 2026) to centrally manage identity, models, quotas, and cost.
>
> Not deployed yet? First follow the [Quick Start in the README](../README.md#quick-start) and run `deploy.ps1`. Each scenario includes tested expected results so you can check your output against them.

![Architecture](images/en/02-architecture.png)

## The Two Teams

| Team | Identity | Available models | Token limit | Monthly budget |
|---|---|---|---|---|
| Team Alpha | Team API key | gpt-5.4, gpt-6-luna, gpt-4.1-mini | Unlimited | $500 |
| Team Intern | Personal Entra ID (the deployer) | gpt-4.1-mini only | 5,000 / minute | $20 |

---

## Preparation (10 Minutes Before the Demo)

Open **PowerShell 7** (`pwsh`, not Windows PowerShell 5.1) in the repository root:

```powershell
# Confirm the terminal is version 7.x and the copilot command is available
$PSVersionTable.PSVersion; (Get-Command copilot).Source

# Generate the Copilot CLI BYOK configuration (the Entra token expires in about 1 hour; rerun before the demo)
.\scripts\setup-copilot-byok.ps1
$env:COPILOT_PROVIDERS_CONFIG = "$HOME\.copilot-aigw-demo\providers.json"

# Smoke test: results should be 200 / 403 / 200 / 401 in order
.\scripts\test-gateway.ps1

# Reset the sample project
.\scripts\reset-demo-app.ps1
```

> `providers.json` contains plaintext credentials. Keep it in your user directory, do not commit it to the repository, and do not open it while screen sharing.
>
> After warming up, wait 3 to 5 minutes before starting: telemetry ingestion takes a few minutes, and Team Intern's token quota also needs time to refill.

---

## Scenario 1: The Developer Experience Stays the Same

```powershell
cd demo-app
copilot --model aigw-alpha/gpt-5.4 -p "Add input validation to calculate_total in pricing.py (reject negative price/qty with ValueError) and round the result to 2 decimals. Then create test_pricing.py with pytest tests and run them." --allow-all-tools
cd ..
```

> You can also switch to `--model aigw-alpha/gpt-6-luna`, or use a prompt in another language such as Chinese. Run `.\scripts\reset-demo-app.ps1` before running it again.

**Expected result** (about 40 to 90 seconds):

```text
 ● Todo added 4 items, 4 dependencies
 PY Read pricing.py 10 lines read
 ● Edit  Edit pricing.py (+5 -1)  Create test_pricing.py (+27)
 $ Shell Run pricing pytest tests
   pytest -q test_pricing.py
 ...  4 passed in 0.03s

Changes    +32 -1
Duration   57s
```

✅ Success when you see `passed` and the `Changes` summary. The number of test cases, line counts, and duration may vary slightly between runs.

**Key point**: Copilot plans, edits code, writes tests, and runs pytest. Every model call goes through the gateway, and the client configuration contains no Foundry key.

## Scenario 2: Who Can Use Which Model

```powershell
copilot --model aigw-intern/gpt-5.4 -p "Say hello"
```

**Expected result** (about 10 seconds):

```text
Authentication failed with provider at https://<gateway-host>/default/models/openai/v1 (HTTP 403).
```

✅ It must be **HTTP 403** (authenticated but not authorized to use this model). Copilot CLI shows "Authentication failed" for both 401 and 403, so check the status code in parentheses.

```powershell
.\scripts\demo-allowlist.ps1
```

**Expected result**:

```text
Team Intern gateway roles (granted per alias):
  √ gpt-4.1-mini  AI Gateway Models User
  × gpt-5.4       (no role)
  × gpt-6-luna    (no role)
Team Intern -> gpt-5.4       HTTP 403  Access denied. ...
Team Intern -> gpt-4.1-mini  HTTP 200  Hello there friend!
```

✅ Only gpt-4.1-mini is checked; the call results show one 403 line and one 200 line.

**Key point**: The intern has the **AI Gateway Models User** role only on gpt-4.1-mini. Calling gpt-5.4 returns **403**, and the request never reaches Foundry.

## Scenario 3: No One Can Hog Resources

```powershell
.\scripts\demo-429.ps1
```

**Expected result** (about 10 seconds):

```text
[1] team-intern -> HTTP 200  tokens=2581  est.cost=$0.001092400
[2] team-intern -> HTTP 200  tokens=2581  est.cost=$0.000401200
[3] team-intern -> HTTP 200  tokens=2581  est.cost=$0.000401200
[4] team-intern -> HTTP 429  Retry-After=29s  Token limit is exceeded. Try again in 29 seconds.
[5] team-intern -> HTTP 429  Retry-After=28s  Token limit is exceeded. Try again in 28 seconds.
```

✅ Success when you see 200 first and then 429. The number of 200 responses (2 to 3) and the Retry-After seconds vary with the remaining quota.

**Key point**: Token limits are applied per caller. Once the quota is used up, the gateway returns **429 + Retry-After**, and other teams are unaffected.

> Why can 3 × 2,581 succeed under a 5,000 TPM limit? The gateway uses a token bucket that allows overdraft. See the [Technical Guide](./technical-guide.md) for details.

## Scenario 4: See Exactly What You Spent

Portal [ai.gateway.azure.com](https://ai.gateway.azure.com) › select your gateway › **Monitoring**: Overview, Models, Policies, Traces

```powershell
.\scripts\show-usage.ps1
```

**Expected result**:

```text
Team              Model        Requests Ok Denied403 Throttled429 EstCostUsd
----              -----        -------- -- --------- ------------ ----------
team-alpha        gpt-5.4            12 12         0            0 0.1648
team-intern       gpt-4.1-mini        8  6         0            2 0.0019
team-intern       gpt-5.4             4  0         4            0 0.0000
```

✅ You can see both teams, team-alpha and team-intern. The intern's gpt-5.4 row has Denied403 counts, and the gpt-4.1-mini row has Throttled429 counts. Exact numbers depend on call volume, and telemetry has a delay of a few minutes.

**Key point**: View requests, denials, throttles, and estimated cost by team × model, ready to use directly for chargeback.

---

## Summary

| | |
|---|---|
| 🛡️ **Secure** | Foundry keys never leave the cloud; developers use Entra identities or team keys that can be revoked |
| 🎯 **Controlled** | Per-model authorization, per-caller token limits, per-team monthly budgets |
| 💰 **Accountable** | Every request has an estimated cost, allocated by team × model |
| ⚡ **Ready out of the box** | Fully managed, created in 1 minute, built-in Monitoring, reproducible in one step with Bicep + CLI |

## FAQ

| Symptom | Resolution |
|---|---|
| `Provider model 'aigw-alpha/gpt-5.4' is not registered` | `$env:COPILOT_PROVIDERS_CONFIG` is not set in the current terminal |
| Script reports `#requires ... PowerShell 7.0` | Switch to a `pwsh` terminal |
| In Scenario 2, calling gpt-4.1-mini also returns 403 | The Entra token has expired, or the role was just assigned and has not taken effect yet: rerun `setup-copilot-byok.ps1` and try again in a few minutes |
| In Scenario 3, the first request already returns 429 | The token quota has not refilled yet; wait 30 seconds and run it again |
| In Scenario 3, every request returns 200 | Increase the number of requests: `.\scripts\demo-429.ps1 -Requests 8` |
| `show-usage.ps1` returns no data | Telemetry has a delay of a few minutes, or widen the time range with `-Since 48h` |
