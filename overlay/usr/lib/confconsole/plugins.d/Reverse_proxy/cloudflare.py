"""Set the token for DNS and certificates"""

import sys

sys.path.insert(0, "/usr/local/lib/turnkey-proxy")
import turnkey_proxy as proxy  # noqa: E402

menu_label = "Cloudflare"
menu_order = -3


def run():
    # forms and file of the Let's Encrypt menu: one token for both
    dns_01 = impByPath("Lets_Encrypt/dns_01.py")
    dns_config = impByPath("Lets_Encrypt/dns_config.py")
    try:
        path, config = dns_01.load_config("cloudflare")
        config = dns_config.edit_config(console, "cloudflare", config)
        if config is None:
            return
        dns_01.save_config(path, config)
        proxy.apply()
        domains = sorted(proxy.zones())
    except (proxy.ProxyError, OSError) as e:
        console.msgbox("Cloudflare", str(e), autosize=True)
        return
    console.msgbox(
        "Cloudflare",
        "The token works. Domains:\n\n" + "\n".join(domains) if domains else
        "The token is saved, but it cannot see any domain. It needs the "
        "permissions Zone / Zone / Read and Zone / DNS / Edit.",
        autosize=True)
