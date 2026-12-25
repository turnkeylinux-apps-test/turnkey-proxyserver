"""Check all the sites"""

import sys

sys.path.insert(0, "/usr/local/lib/turnkey-proxy")
import turnkey_proxy as proxy  # noqa: E402

menu_label = "Status"
menu_order = -1


def run():
    lines = []
    try:
        for name in sorted(proxy.load()):
            lines.append(name)
            lines += [("  [ok] " if good else "  [NO] ") + text
                      for good, text in proxy.check(name)]
    except proxy.ProxyError as e:
        lines.append(str(e))
    console.scrollbox("Status", "\n".join(lines) or "No published sites.")
