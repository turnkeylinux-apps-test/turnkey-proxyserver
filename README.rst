Proxy Server - publish web applications with HTTPS
==================================================

One address on the Internet, many web applications in the local network. This
appliance receives the visitors with `nginx`_, and hands them to the right
machine by the name they asked for.

This is an unofficial **test build**. Do not use it in production.

This appliance includes all the standard features in `TurnKey Core`_, and on
top of that:

- nginx as reverse proxy: HTTP is redirected to HTTPS, WebSocket works, names
  that are not published get no answer.
- A *Reverse proxy* menu in Confconsole, to use over SSH:

   - **Sites**: add, change, disable, remove and check the redirections.
   - **Cloudflare**: the token used for dynamic DNS and certificates.
   - **Certificate**: Let's Encrypt, also for a whole domain (\*.example.com).
   - **Status**: application, certificate and DNS of every site.

- Dynamic DNS: ddclient keeps the names of the sites on the public address of the
  network. Only with Cloudflare.
- Webmin modules for configuring Postfix.

First steps
-----------

1. On the router, forward ports 80 and 443 to the appliance.
2. Connect with SSH as root and run ``confconsole``, then *Advanced menu*,
   *Reverse proxy*.
3. *Cloudflare*: enter an API token with the permissions Zone / Zone / Read and
   Zone / DNS / Edit.
4. *Certificate*: choose dns-01, cloudflare, and enter \*.example.com
5. *Sites*: enter the public name and the address of the application.

The same from the command line::

    turnkey-proxy token
    turnkey-proxy add app.example.com http://192.168.1.10:8080 --dns
    turnkey-proxy list
    turnkey-proxy check app.example.com

The applications
----------------

They receive the real address of the visitor in X-Forwarded-For. They must trust
that header only if it comes from the address of this proxy.

The certificate of an https application is checked. The check can be turned off
for a single site, when the application has a self-signed certificate.

Files
-----

- /etc/turnkey-proxy/sites.json: the redirections
- /etc/dehydrated/lexicon_cloudflare.yml: the token, readable by root only. A
  copy is in /etc/ddclient.conf
- /etc/nginx/turnkey-proxy-extra/NAME.conf: directives of nginx to add by hand to
  a site. Then run ``turnkey-proxy apply``

Lexicon is installed without the libraries of some DNS providers, such as
route53. To add them (870 MB)::

    /usr/local/src/venv/lexicon/bin/pip install 'dns-lexicon[full]'

Credentials *(passwords set at first boot)*
-------------------------------------------

-  Webmin, SSH: username **root**


.. _nginx: https://nginx.org/
.. _TurnKey Core: https://www.turnkeylinux.org/core
