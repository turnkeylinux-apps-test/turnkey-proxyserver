"""Get a certificate for the sites"""

import os
import sys

sys.path.insert(0, "/usr/local/lib/turnkey-proxy")
import turnkey_proxy as proxy  # noqa: E402

menu_label = "Certificate"
menu_order = -2


def run():
    sites = proxy.load()
    if proxy.self_signed():
        text = "The proxy still has its first, self-signed certificate."
    else:
        text = "The proxy has a certificate."
        missing = sorted(name for name in sites if not proxy.covered(name))
        if missing:
            text += " It is not valid for:\n\n" + "\n".join(missing)
        elif sites:
            text += " It is valid for all the sites."
    answer = console.yesno(
        text + "\n\nAll the sites use one certificate. With the Cloudflare "
        "token, choose dns-01 and a name such as *.example.com, valid for all "
        "the sites of the domain.\n\nGet a new certificate?", autosize=True)
    if answer == "ok":
        # the wizard of Confconsole
        plugins = os.path.dirname(os.path.dirname(PLUGIN_PATH))
        return os.path.join(plugins, "Lets_Encrypt", "get_certificate.py")
