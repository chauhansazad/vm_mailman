# Testing on a disposable VM

Never run these steps on a production mail server.

## Phase 1 test (Debian 13, about 20 minutes)

1. Create a fresh Debian 13 VM (2 GB RAM, 20 GB disk) with a hostname such
   as `vmtest.example.test`. Take a snapshot.
2. Install Virtualmin with the official installer, following
   https://www.virtualmin.com/download/ (choose the default LAMP bundle).
3. Mark the machine as a test host, so VM-only tests are allowed to run:
   `touch /etc/virtualmin-mailman-test-host`
4. Install Mailman 3 from Debian's own packages:
   `apt-get install mailman3 mailman3-web` (accept the defaults; the
   packages use SQLite by default, which is fine for this phase).
5. Build and install this branch of the plugin:
   ```
   git clone -b phase1-foundation https://github.com/chauhansazad/vm_mailman virtualmin-mailman
   tar czf virtualmin-mailman.wbm.gz --exclude=.git virtualmin-mailman
   /usr/share/webmin/install-module.pl virtualmin-mailman.wbm.gz
   ```
6. Take a checksum of config that must not change:
   `md5sum /etc/postfix/main.cf /etc/mailman3/mailman.cfg /etc/apache2/sites-enabled/* > /root/before.md5`
7. As the master admin, open Virtualmin → (any domain) → Mailman → **Mailman 3
   Status**. Expected: services shown, REST API "Connected" with the Mailman
   version, Postfix rows reflecting the real `postconf` values.
8. Log in as a domain owner and open `/virtualmin-mailman/mm3_status.cgi`
   directly. Expected: "Only the master administrator can view Mailman 3
   status".
9. `md5sum -c /root/before.md5` must report every file OK.

## Unit tests (any machine)

```
WEBMIN_ROOT=/usr/share/webmin prove t/mm3-rest.t
```
