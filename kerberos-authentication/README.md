# Kerberos Authentication

## 1. Overview

This module implements centralized authentication
using MIT Kerberos 5 for the Team 6 Kerberos File Server project.

The component provides a Kerberos Key Distribution Center (KDC),
administrative services, user principals, service principals,
password policies and ticket-based authentication.

## 2. Architecture

Kerberos Realm: LAB.TEST

Kerberos KDC:
- Hostname: kdc.lab.test
- IP address: 192.168.56.10

Kerberos Client:
- Hostname: client.lab.test
- IP address: 192.168.56.40

Administrative server: kdc.lab.test

## 3. Software Environment

- Operating system: Ubuntu 22.04 LTS
- Kerberos implementation: MIT Kerberos 5
- KDC package: krb5-kdc
- Administration package: krb5-admin-server
- Client package: krb5-user

## 4. Implemented Features

- Kerberos Realm initialization.
- KDC configuration and administration.
- User and administrative principal management.
- Service principal management.
- Password policy configuration.
- Ticket lifetime and renewable lifetime configuration.
- TGT and TGS acquisition and verification.
- Keytab-based authentication.
- Authentication event logging.
- Administrative event logging.

## 5. Password Policy

The strong-users policy defines:

- Minimum password length: 12 characters.
- Minimum character classes: 3.
- Password maximum lifetime: 90 days.
- Password history: 5 previous keys.
- Maximum failed authentication attempts: 5.
- Failure count reset interval: 5 minutes.
- Account lockout duration: 15 minutes.

## 6. Kerberos Ticket Configuration

- Maximum ticket lifetime: 10 hours.
- Maximum renewable lifetime: 7 days.
- Pre-authentication: enabled.
- Encryption: AES256 and AES128.

## 7. Directory Structure

- kdc/ - KDC configuration files.
- client/ - Kerberos client configuration.
- scripts/ - deployment and configuration scripts.
- tests/ - authentication tests.
- screenshots/ - implementation evidence.

## 8. Security Considerations

The repository must not contain:

- Kerberos keytab files.
- Kerberos database files.
- KDC stash files.
- User passwords.
- Private credentials or ticket caches.

Sensitive key material must be transferred
to the corresponding services through a secure channel.

## 9. Integration

This component provides Kerberos authentication
for the LDAP and NFS components of the project.

The NFS service principal and its keytab
will be configured for the agreed NFS server FQDN.

NFS server deployment and RPCSEC_GSS configuration
are outside the scope of this module.

## 10. Implementation Status

The KDC, administrative server, password policies,
ticket issuance and keytab authentication have been
implemented and tested.

Deployment automation and final integration tests
are being prepared.
