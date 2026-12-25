"""Add, change and remove redirections"""

import ssl
import sys

sys.path.insert(0, "/usr/local/lib/turnkey-proxy")
import turnkey_proxy as proxy  # noqa: E402

menu_label = "Sites"
menu_order = -4

ADD = "Add"
FORM = (
    "Public name: the address typed by the visitors.\n"
    "Application: where the proxy finds it, with http:// or https:// and the "
    "port if it is not the usual one.")


def message(title, text):
    console.msgbox(title, text, autosize=True)


def attempt(title, function, *args, **values):
    """Run a change, show the error if any"""
    try:
        function(*args, **values)
    except (proxy.ProxyError, OSError) as e:
        message(title, str(e))
        return False
    return True


def show_check(name):
    lines = [("[ok] " if good else "[NO] ") + text
             for good, text in proxy.check(name)]
    message(name, "\n".join(lines))


def ask_verify(name, target):
    """None: go back to the form"""
    if not target.startswith("https:"):
        return True
    try:
        proxy.probe(name, target)
    except ssl.SSLCertVerificationError as e:
        answer = console.yesno(
            f"The certificate of {target} is not valid for {name}:\n"
            f"{e.verify_message}\n\n"
            "Publish it without checking the certificate? Do it only if the "
            "application is on a network that you trust.",
            autosize=True, defaultno=True)
        return False if answer == "ok" else None
    except OSError:
        pass    # the final check tells it
    return True


def edit(name=None):
    """Form of a new site, or of the site NAME. True if something changed"""
    site = proxy.load().get(name, {})
    values = [name or "", site.get("target", "http://"),
              str(site.get("upload", 64))]
    while True:
        labels = ["Public name", "Application", "Max upload MB"]
        fields = [(label, i, 0, value, i, 15, 45, 255)
                  for i, (label, value) in enumerate(zip(labels, values), 1)]
        if name:
            fields = fields[1:]
        code, entered = console.form(name or "New site", FORM, fields,
                                     ok_label="Save", autosize=True)
        if code != "ok":
            return False
        values = ([name] if name else []) + list(entered)
        try:
            public = proxy.valid_name(values[0])
            target = proxy.valid_target(values[1])
            upload = proxy.valid_upload(values[2])
        except proxy.ProxyError as e:
            message("Check the values", str(e))
            continue
        verify = site["verify"] if target == site.get("target") \
            else ask_verify(public, target)
        if verify is None:
            continue
        dns = bool(site.get("dns"))
        if not name and proxy.has_credentials():
            dns = console.yesno(
                f"Create {public} on Cloudflare and keep it on the public "
                "address of this network?", autosize=True) == "ok"
        if attempt("Not saved", proxy.put, public, target, verify=verify,
                   upload=upload, dns=dns, new=not name,
                   enabled=site.get("enabled", True)):
            show_check(public)
            return True


def site_menu(name):
    while name in proxy.load():
        site = proxy.load()[name]
        choices = [
            ("Check", "Application, certificate and DNS"),
            ("Edit", site["target"]),
            ("Disable", "Stop publishing, keep the settings") if site["enabled"]
            else ("Enable", "Publish again"),
            ("Dynamic DNS", "On: turn off" if site["dns"] else "Off: turn on"),
        ]
        if site["target"].startswith("https:"):
            choices.append(("Certificate", "Of the application, checked: ignore"
                            if site["verify"] else
                            "Of the application, not checked: check"))
        choices.append(("Remove", "Delete the redirection"))
        code, choice = console.menu(name, f"{name}\n", choices)
        if code != "ok":
            return
        if choice == "Check":
            show_check(name)
        elif choice == "Edit":
            edit(name)
        elif choice in ("Enable", "Disable"):
            attempt("Not changed", proxy.change, name,
                    enabled=choice == "Enable")
        elif choice == "Dynamic DNS":
            attempt("Not changed", proxy.change, name, dns=not site["dns"])
        elif choice == "Certificate":
            attempt("Not changed", proxy.change, name,
                    verify=not site["verify"])
        elif choice == "Remove" and console.yesno(
                f"Remove {name} from the proxy?\n\nThe DNS record, if any, "
                "stays on Cloudflare.", autosize=True, defaultno=True) == "ok":
            attempt("Not removed", proxy.remove, name)


def run():
    while True:
        try:
            sites = proxy.load()
        except proxy.ProxyError as e:
            message("Sites", str(e))
            return
        if not sites:
            # a menu with one entry only would not be shown
            if not edit():
                return
            continue
        choices = [(ADD, "Publish another application")]
        choices += [(name, site["target"] if site["enabled"] else "disabled")
                    for name, site in sorted(sites.items())]
        code, choice = console.menu("Sites", "Published sites\n", choices)
        if code != "ok":
            return
        if choice == ADD:
            edit()
        else:
            site_menu(choice)
