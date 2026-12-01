"""Simple order pricing utilities used in the Copilot + AI Gateway demo."""


def calculate_total(items, discount_code=None):
    total = 0
    for item in items:
        total += item["price"] * item["qty"]
    if discount_code == "VIP10":
        total = total * 0.9
    return total
