#Requires -Version 7.0
# Restore demo-app to its pre-demo initial state (run before every rehearsal / live demo).
# 将 demo-app 恢复到演示前的初始状态（每次彩排 / 正式演示前运行）
$app = Join-Path $PSScriptRoot '..\demo-app'
@'
"""Simple order pricing utilities used in the Copilot + AI Gateway demo."""


def calculate_total(items, discount_code=None):
    total = 0
    for item in items:
        total += item["price"] * item["qty"]
    if discount_code == "VIP10":
        total = total * 0.9
    return total
'@ | Set-Content (Join-Path $app 'pricing.py') -Encoding utf8NoBOM
Remove-Item (Join-Path $app 'test_pricing.py'), (Join-Path $app '.pytest_cache'), (Join-Path $app '__pycache__') -Recurse -Force -ErrorAction SilentlyContinue
Write-Host 'demo-app reset.' -ForegroundColor Green
