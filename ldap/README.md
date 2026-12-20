# Настройка OpenLDAP и SSSD для NFS

Эта инструкция рассчитана на Ubuntu 22.04/24.04. Сервер OpenLDAP работает на
`kdc.lab.test` (`192.168.56.10`). Служба SSSD получает из LDAP пользователей
и группы на `nfs-server.lab.test` (`192.168.56.30`) и `client.lab.test`
(`192.168.56.40`).

Выполняй команды из корня репозитория на каждой машине. Для нового клона:

```bash
git clone --branch feature/ldap-unix-auth \
  https://github.com/alesyacurtis/ubia-final-project.git
cd ubia-final-project
```

На сервере LDAP и его клиентах команда `getent ahostsv4 kdc.lab.test`
должна показывать `192.168.56.10`. В LDAP-запросах используй имя
`kdc.lab.test`, поскольку на него выпущен TLS-сертификат.

## 1. Установи OpenLDAP на kdc.lab.test

```bash
sudo apt update
sudo apt install -y slapd ldap-utils openssl ca-certificates

sudo ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// \
  -b cn=config '(olcSuffix=*)' olcSuffix olcRootDN
```

Ожидаемый суффикс каталога — `dc=lab,dc=test`, а DN администратора —
`cn=admin,dc=lab,dc=test`. Если на свежей установке суффикс другой,
выполни `sudo dpkg-reconfigure slapd`. Укажи домен `lab.test`, организацию
`UBIA Lab` и задай пароль администратора LDAP. После этого повтори проверку.

## 2. Выпусти сертификаты для StartTLS на kdc.lab.test

Выполни блок один раз на новом стенде. Если CA уже создан, используй
существующие сертификаты, чтобы сохранить доверие настроенных клиентов.

```bash
(
  set -e
  umask 077
  mkdir -p ~/ubia-lab-pki
  cd ~/ubia-lab-pki

  if [[ -e ca.key || -e ca.crt ]]; then
    echo 'Лабораторный CA уже существует. Используй существующие файлы.'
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

## 3. Примени настройки TLS и ACL на kdc.lab.test

Выполни из корня репозитория. Эти ACL разрешают чтение тестовых POSIX-записей
через TLS. Право изменять каталог остаётся у администратора LDAP.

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
    echo 'Ожидалась ровно одна LDAP-база с суффиксом dc=lab,dc=test.'
    exit 1
  fi

  sed "s|@DATABASE_DN@|$database_dn|" ldap/ldif/acl.ldif.in |
    sudo ldapmodify -Q -Y EXTERNAL -H ldapi:///
)

export LDAPTLS_CACERT=/usr/local/share/ca-certificates/ubia-lab-ca.crt
ldapwhoami -x -ZZ -H ldap://kdc.lab.test
```

Ожидаемый результат `ldapwhoami` — `anonymous`. Это значит, что соединение
через StartTLS установлено и запрос выполнен без входа под администратором.

## 4. Импортируй пользователей и группы на kdc.lab.test

На свежем каталоге импортируй LDIF один раз. При запросе введи пароль
администратора LDAP.

```bash
export LDAPTLS_CACERT=/usr/local/share/ca-certificates/ubia-lab-ca.crt

ldapadd -x -ZZ -H ldap://kdc.lab.test \
  -D 'cn=admin,dc=lab,dc=test' -W -f ldap/ldif/directory.ldif

ldapsearch -x -ZZ -LLL -H ldap://kdc.lab.test \
  -b 'ou=People,dc=lab,dc=test' '(objectClass=posixAccount)' \
  uid uidNumber gidNumber
```

Ожидаются три записи:

| Пользователь | UID | Основная группа | Дополнительная группа |
|---|---:|---|---|
| `nfsuser` | `5001` | `nfs_users` (`5001`) | — |
| `nfsadmin` | `5002` | `nfs_admins` (`5002`) | `nfs_users` (`5001`) |
| `nfsguest` | `5003` | `nfsguest` (`5003`) | — |

## 5. Подключи SSSD на nfs-server.lab.test

Скопируй публичный сертификат CA со своего LDAP-сервера. Исходный путь
на `kdc.lab.test` — `/usr/local/share/ca-certificates/ubia-lab-ca.crt`.
На NFS-сервере сохрани файл как `~/ubia-lab-ca.crt`. Закрытые ключи
остаются на сервере LDAP.

На NFS-сервере выполни из корня репозитория:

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

Если запрос показывает `nfsuser` с UID и GID `5001`, установи шаблон SSSD:

```bash
sudo install -o root -g root -m 0600 \
  unix-auth/configs/sssd-nss.conf /etc/sssd/sssd.conf
sudo sssctl config-check
sudo systemctl enable sssd
sudo systemctl restart sssd
```

Проверь, что строки `passwd:` и `group:` в `/etc/nsswitch.conf` содержат
`sss`. Если его нет, добавь `sss` через `sudoedit /etc/nsswitch.conf`,
сохранив текущие источники и их порядок.

```bash
grep -E '^(passwd|group):' /etc/nsswitch.conf
getent -s sss passwd nfsuser nfsadmin nfsguest
getent -s sss group nfs_users nfs_admins nfsguest
getent -s files passwd nfsuser nfsadmin nfsguest
getent -s files group nfs_users nfs_admins nfsguest
id nfsadmin
```

`getent -s sss` проверяет записи из SSSD. `getent -s files` показывает
локальные записи. Если одни и те же имена есть в обоих источниках,
согласуй переход с локальных записей на LDAP перед общей демонстрацией.
При порядке `files ... sss` локальная запись пользователя может иметь
приоритет. В итоговом `id nfsadmin` ожидаются основная группа
`5002(nfs_admins)` и дополнительная `5001(nfs_users)`.

На `client.lab.test` можно повторить этот этап для проверки поиска
пользователей до подключения Kerberos и PAM.

## 6. Сверь числовые группы в правах NFS

На NFS-сервере запусти `getfacl -n` для фактических путей экспортов
и сравни права с настройками участника 3:

| Каталог | Группа | Ожидаемые права группы |
|---|---|---|
| `shared` | `nfs_users` (`5001`) | Чтение и запись |
| `private` | `nfs_admins` (`5002`) | Чтение и запись |
| `readonly` | `nfs_users` (`5001`) | Чтение |

## Вход через Kerberos и PAM

Используй `sssd-nss.conf` на NFS-сервере для получения пользователей и групп.
На клиенте `client.lab.test` используй `sssd-pam.conf` для получения тех же
пользователей из LDAP и проверки паролей через Kerberos.

### Подготовка KDC и клиента

В realm `LAB.TEST` должны существовать `nfsuser@LAB.TEST`,
`nfsadmin@LAB.TEST` и `nfsguest@LAB.TEST`. Также нужен машинный principal
`host/client.lab.test@LAB.TEST`, ключ которого устанавливается на клиенте
в `/etc/krb5.keytab` с правами `0600`.

Для Ubuntu 24.04 установи KDC штатными пакетами `krb5-kdc` и
`krb5-admin-server`. Используй `krb5.conf`, `kdc.conf` и `kadm5.acl`
из папки `kerberos-authentication/kdc/`. На свежем сервере после установки
конфигурации создай realm командой `sudo krb5_newrealm`. Скрипты
`install-kdc.sh` и `configure-realm.sh` в модуле рассчитаны на Ubuntu 22.04.

Если на отдельном стенде с MIT Kerberos и OpenLDAP возникает ошибка
`PAC check failed` после успешной проверки TGT по keytab, проверь
конфигурацию KDC. Для нашего самостоятельного realm, где UID и группы
берутся из LDAP, параметр `disable_pac = true` добавляется в секцию
`LAB.TEST` файла `/etc/krb5kdc/kdc.conf`, после чего перезапускается
`krb5-kdc`. На клиенте проверка TGT остаётся включённой
(`krb5_validate = true`).

### Настройка PAM на клиенте

При уже работающих LDAP, NSS и StartTLS выполни из корня репозитория:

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

В списке keytab ожидается `host/client.lab.test@LAB.TEST`.
Из обычной сессии локального пользователя проверь вход под LDAP-пользователем:

```bash
su - nfsuser
whoami
id
pwd
klist
```

Вводи Kerberos-пароль пользователя. Выполняй `klist` сразу после входа,
до ручного `kinit`. Повтори проверку для `nfsadmin` и `nfsguest`.

### Фактические результаты

На `client.lab.test` с Ubuntu 24.04.1 LTS успешно проверен вход через PAM
командой `su -` для всех трёх пользователей. При первом входе были созданы
домашние каталоги. В каждой новой сессии `klist` показал
`krbtgt/LAB.TEST@LAB.TEST` для соответствующего principal.

| Пользователь | UID | Основная группа | Дополнительная группа | Домашний каталог |
|---|---:|---|---|---|
| `nfsuser` | `5001` | `nfs_users` (`5001`) | — | `/home/nfsuser` |
| `nfsadmin` | `5002` | `nfs_admins` (`5002`) | `nfs_users` (`5001`) | `/home/nfsadmin` |
| `nfsguest` | `5003` | `nfsguest` (`5003`) | — | `/home/nfsguest` |

Проверка доступа к `shared`, `private` и `readonly` через NFS с
`sec=krb5p` проводится на общем стенде с NFS-сервером.
