#!/usr/bin/env python3
"""Prevent courier payout UI from selecting the restricted legacy RPC overload."""
from pathlib import Path
import re

courier = Path("courier.html").read_text(encoding="utf-8")
match = re.search(
    r"db\.rpc\(\s*['\"]request_courier_payout['\"]\s*,\s*\{([^}]*)\}",
    courier,
)
if not match:
    raise SystemExit("FAIL: request_courier_payout RPC call was not found.")

arguments = match.group(1)
required = ("p_organization_id:", "p_amount_egp:", "p_note:", "p_member_code:")
missing = [name for name in required if name not in arguments]
if missing:
    raise SystemExit(
        "FAIL: payout call must pass all four arguments to select the authenticated overload: "
        + ", ".join(missing)
    )

print("OK: courier payout UI calls the authenticated four-argument RPC overload.")
