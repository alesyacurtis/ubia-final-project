# Setting up OpenLDAP and SSSD for NFS

This guide covers Ubuntu 22.04 and 24.04. OpenLDAP runs on
`kdc.lab.test` (`192.168.56.10`). SSSD retrieves users and groups
from LDAP on `nfs-server.lab.test` (`192.168.56.30`) and
`client.lab.test` (`192.168.56.40`).

Run the commands from the repository root on the indicated machine. For a fresh clone:

```bash
git clone --branch feature/ldap-unix-auth \
  https://github.com/alesyacurtis/ubia-final-project.git
cd ubia-final-project
```

On the LDAP server and its clients, `getent ahostsv4 kdc.lab.test`
should return `192.168.56.10`. Use `kdc.lab.test` in LDAP requests
because the TLS certificate was issued for that hostname.

## 1. Install OpenLDAP on kdc.lab.test

```bash
sudo apt update
sudo apt install -y slapd ldap-utils openssl ca-certificates

sudo ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// \
  -b cn=config '(olcSuffix=*)' olcSuffix olcRootDN
```

The expected directory suffix is `dc=lab,dc=test` and the administrator DN is
`cn=admin,dc=lab,dc=test`. If a fresh installation uses a different suffix,
run `sudo dpkg-reconfigure slapd`. Enter `lab.test` as the domain and
`UBIA Lab` as the organization, then set the LDAP administrator password.
Repeat the check.

## 2. Issue StartTLS certificates on kdc.lab.test

Run this block once on a new testbed. If the certificate authority (CA)
already exists, reuse the existing certificates to keep the configured
clients' trust settings valid.

```bash
(
  set -e
  umask 077
  mkdir -p ~/ubia-lab-pki
  cd ~/ubia-lab-pki

  if [[ -e ca.key || -e ca.crt ]]; then
    echo 'The lab CA already exists. Reuse the existing files.'
    exit 1
  fi

  openssl req -x509 -newkey rsa:3072 -nodes -days 365 \
    -keyout ca.key -out ca.crt -subj '/CN=UBIA Lab CA' \
    -addext 'basicConstraints=critical,CA:TRUE,pathlen:0' \
    -addext 'keyUsage=critical,keyCertSign,cRLSign'

  openssl req -new -newkey rsa:3072 -nodes \
    -keyout ldap.key -out ldap.csr -subj '/CN=kdc.lab.test'

  cat > ldap.ext <<'EOF'
basicConstraints=critical,CA:FALSE
keyUsage=critical,digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=DNS:kdc.lab.test
EOF

  openssl x509 -req -in ldap.csr -CA ca.crt -CAkey ca.key \
    -CAcreateserial -days 180 -extfile ldap.ext -out ldap.crt

  sudo install -d -m 0755 /etc/ldap/ubia
  sudo install -m 0644 ldap.crt /etc/ldap/ubia/ldap.crt
  sudo install -o root -g openldap -m 0640 ldap.key /etc/ldap/ubia/ldap.key
  sudo install -m 0644 ca.crt /usr/local/share/ca-certificates/ubia-lab-ca.crt
  sudo update-ca-certificates
)
```

## 3. Apply the TLS and access control settings on kdc.lab.test

Run these commands from the repository root. These access control lists
(ACLs) allow the test POSIX entries to be read over TLS. Only the LDAP
administrator can modify the directory.

```bash
sudo ldapmodify -Q -Y EXTERNAL -H ldapi:/// -f ldap/ldif/tls.ldif

(
  set -euo pipefail

  database_dn="$(
    sudo ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// \
      -b cn=config '(olcSuffix=dc=lab,dc=test)' dn |
      sed -n 's/^dn: //p'
  )"

  if [[ -z "$database_dn" || "$database_dn" == *$'\n'* ]]; then
    echo 'Expected exactly one LDAP database with the suffix dc=lab,dc=test.'
    exit 1
  fi

  sed "s|@DATABASE_DN@|$database_dn|" ldap/ldif/acl.ldif.in |
    sudo ldapmodify -Q -Y EXTERNAL -H ldapi:///
)

export LDAPTLS_CACERT=/usr/local/share/ca-certificates/ubia-lab-ca.crt
ldapwhoami -x -ZZ -H ldap://kdc.lab.test
```

The expected output from `ldapwhoami` is `anonymous`. This indicates
that the connection used StartTLS and the request ran with an anonymous bind.

## 4. Import users and groups on kdc.lab.test

Import the LDIF once on a fresh directory. Enter the LDAP administrator
password when prompted.

```bash
export LDAPTLS_CACERT=/usr/local/share/ca-certificates/ubia-lab-ca.crt

ldapadd -x -ZZ -H ldap://kdc.lab.test \
  -D 'cn=admin,dc=lab,dc=test' -W -f ldap/ldif/directory.ldif

ldapsearch -x -ZZ -LLL -H ldap://kdc.lab.test \
  -b 'ou=People,dc=lab,dc=test' '(objectClass=posixAccount)' \
  uid uidNumber gidNumber
```

The query should return these three accounts.

| User | UID | Primary group | Supplementary group |
|---|---:|---|---|
| `nfsuser` | `5001` | `nfs_users` (`5001`) | — |
| `nfsadmin` | `5002` | `nfs_admins` (`5002`) | `nfs_users` (`5001`) |
| `nfsguest` | `5003` | `nfsguest` (`5003`) | — |

## 5. Configure SSSD on nfs-server.lab.test

Copy the public CA certificate from
`/usr/local/share/ca-certificates/ubia-lab-ca.crt` on `kdc.lab.test` to
`~/ubia-lab-ca.crt` on the NFS server. Keep the private keys on the LDAP server.

On the NFS server, run the following from the repository root.

```bash
sudo apt update
sudo apt install -y ca-certificates ldap-utils sssd-ldap sssd-tools libnss-sss

sudo install -m 0644 ~/ubia-lab-ca.crt \
  /usr/local/share/ca-certificates/ubia-lab-ca.crt
sudo update-ca-certificates

LDAPTLS_CACERT=/usr/local/share/ca-certificates/ubia-lab-ca.crt \
  ldapsearch -x -ZZ -LLL -H ldap://kdc.lab.test \
  -b 'ou=People,dc=lab,dc=test' '(uid=nfsuser)' uid uidNumber gidNumber
```

If the query returns `nfsuser` with UID and GID `5001`, install the SSSD profile.

```bash
sudo install -o root -g root -m 0600 \
  unix-auth/configs/sssd-nss.conf /etc/sssd/sssd.conf
sudo sssctl config-check
sudo systemctl enable sssd
sudo systemctl restart sssd
```

Check that the `passwd:` and `group:` entries in `/etc/nsswitch.conf` include
`sss`. If either entry is missing `sss`, add it with
`sudoedit /etc/nsswitch.conf`, preserving the existing sources and their order.

```bash
grep -E '^(passwd|group):' /etc/nsswitch.conf
getent -s sss passwd nfsuser nfsadmin nfsguest
getent -s sss group nfs_users nfs_admins nfsguest
getent -s files passwd nfsuser nfsadmin nfsguest
getent -s files group nfs_users nfs_admins nfsguest
id nfsadmin
```

`getent -s sss` checks entries returned by SSSD. `getent -s files` checks
local entries. If the same names appear in both sources, coordinate the
migration from local accounts to LDAP before the shared demonstration.
With `files ... sss`, a local user entry may take precedence.
The `id nfsadmin` output should show primary group `5002(nfs_admins)`
and supplementary group `5001(nfs_users)`.

You can repeat this step on `client.lab.test` to verify identity lookup
before configuring Kerberos and PAM.

## 6. Check the numeric group IDs on the NFS exports

On the NFS server, run `getfacl -n` on the actual export paths and compare
the permissions with the NFS configuration prepared by Participant 3.

| Directory | Group | Expected group access |
|---|---|---|
| `shared` | `nfs_users` (`5001`) | Read and write |
| `private` | `nfs_admins` (`5002`) | Read and write |
| `readonly` | `nfs_users` (`5001`) | Read only |

## Kerberos and PAM login

Use `sssd-nss.conf` on the NFS server for user and group lookup. On
`client.lab.test`, use `sssd-pam.conf` to retrieve the same LDAP
identities and verify passwords through Kerberos.

### Prepare the KDC and client

The `LAB.TEST` realm must contain `nfsuser@LAB.TEST`, `nfsadmin@LAB.TEST`,
and `nfsguest@LAB.TEST`. It also needs the host principal
`host/client.lab.test@LAB.TEST`. Install that principal's key in
`/etc/krb5.keytab` on the client with mode `0600`.

On Ubuntu 24.04, install the KDC using the distribution packages
`krb5-kdc` and `krb5-admin-server`. Use `krb5.conf`, `kdc.conf`, and
`kadm5.acl` from `kerberos-authentication/kdc/`. On a fresh server,
install these configurations and initialize the realm with
`sudo krb5_newrealm`. The module's `install-kdc.sh` and
`configure-realm.sh` scripts target Ubuntu 22.04.

If a separate MIT Kerberos and OpenLDAP lab reports `PAC check failed`
after successfully validating the TGT against the keytab, check the KDC
configuration. In our standalone realm, LDAP supplies the UIDs and group
memberships. Set `disable_pac = true` in the `LAB.TEST` realm section of
`/etc/krb5kdc/kdc.conf` and restart `krb5-kdc`. Keep TGT validation
enabled on the client with `krb5_validate = true`.

### Configure PAM on the client

Once LDAP, NSS, and StartTLS are working, run these commands from the
repository root.

```bash
sudo apt install -y krb5-user sssd-krb5 libpam-sss
sudo install -m 0644 kerberos-authentication/client/krb5.conf /etc/krb5.conf
sudo klist -k /etc/krb5.keytab

sudo install -o root -g root -m 0600   unix-auth/configs/sssd-pam.conf /etc/sssd/sssd.conf
sudo sssctl config-check
sudo pam-auth-update --enable sss
sudo pam-auth-update --enable mkhomedir
sudo systemctl restart sssd
```

The keytab listing should include `host/client.lab.test@LAB.TEST`. For a
preliminary check, switch from an ordinary local user session with
`su - nfsuser` and enter the user's Kerberos password.

For the final console login test, sign out of the local account on
`client.lab.test` and sign in directly as `nfsuser` at the GNS3 console.
Run the following checks in the new session.

```bash
whoami
id
pwd
klist
```

Run `klist` immediately after signing in, before running `kinit`
manually. Repeat the console test for `nfsadmin` and `nfsguest`.

### Observed results

All three users signed in through PAM at the GNS3 console on
`client.lab.test` running Ubuntu 24.04.1 LTS. PAM created their home
directories on first login. In each new session, `klist` showed the
ticket-granting ticket `krbtgt/LAB.TEST@LAB.TEST` for the corresponding
user principal.

| User | UID | Primary group | Supplementary group | Home directory |
|---|---:|---|---|---|
| `nfsuser` | `5001` | `nfs_users` (`5001`) | — | `/home/nfsuser` |
| `nfsadmin` | `5002` | `nfs_admins` (`5002`) | `nfs_users` (`5001`) | `/home/nfsadmin` |
| `nfsguest` | `5003` | `nfsguest` (`5003`) | — | `/home/nfsguest` |

We also verified access to `shared`, `private`, and `readonly` over NFS
using `sec=krb5p` on the shared GNS3 testbed.
