# Network / internal services

1. Confirm scope and the exact target: host(s), port(s), protocol.
2. `nmap -sT -sV -Pn` (bounded top-1000 or a targeted list); write output to a
   file and read the relevant part.
3. Fingerprint each service; read `ctf-fingerprints` for that product.
4. Try default/weak credentials with a **bounded** list from `$SECLISTS`; one
   pair per service, not a blind hydra run.

## Service checklist

| Service | Cheap checks |
|---|---|
| SSH | banner/version, key auth, username enumeration |
| FTP | anonymous login, writable dirs, exposed backups |
| SMB | `smbclient -L`, `enum4linux-ng`, null session, shares |
| LDAP | anonymous bind, base DN, attributes |
| Kerberos | realm discovery, user enumeration (see `ad.md`) |
| Redis | `redis-cli -h host` `INFO`, `CONFIG GET`, `KEYS *` |
| MySQL/Postgres | default creds, file read, UDF |
| SNMP | `snmpwalk -v2c -c public` |
| SMTP | `swaks`, VRFY/EXPN, open relay |
| Docker/K8s | exposed API, auth, secrets, mounted token |

## Pivoting

- `ssh -L/-R/-D` when SSH credentials exist.
- `chisel`, `ligolo`, `suo5`, `sshuttle` for a tunnel.
- `proxychains4` only after the tunnel is proven reachable.
- Bound every brute force by time and a small list; a lockout is evidence.
- Do not leave listeners, shells or tunnels running when you stop.
