# Playbooks — how to work a challenge

Short, tool-aware playbooks. They encode *order of operations*, not answers:
always prefer an observation from the target over a guess from this file.

Use `ctf-playbooks` to print the combined file, `ctf-playbooks list` for the
index, or `ctf-playbooks <category>` for one category. See `fingerprints.md`
for product-specific paths and default credentials.

## Universal loop

```
1. Identify   — what is this? (file type, service banner, source leak)
2. Bound it   — what must be true for the goal to be reachable?
3. Cheapest test first — the test that eliminates the most hypotheses
4. Record     — raw response or command output in /work/notes
5. Only then automate
```

If two consecutive attempts produce no new information, stop and re-identify.

## Categories

| File | Use when |
|---|---|
| `web.md` | HTTP, source, sessions, uploads, injection, SSRF/XXE |
| `pwn.md` | a binary/service with memory corruption or a crash oracle |
| `reverse.md` | a program with a check: native, .NET, APK, wasm, VM |
| `crypto.md` | numbers, keys, oracles, PRNG, lattices, classical ciphers |
| `forensics.md` | pcap, disk/memory image, document, firmware, timeline |
| `stego.md` | image/audio/QR hidden data, trailing bytes, LSB |
| `network.md` | hosts/ports, SSH/SMB/LDAP/Redis/SNMP, pivoting |
| `ad.md` | domain, DC, Kerberos, ADCS, relay, lateral movement |
| `misc.md` | encoding chains, jails, games/VMs, AI artefacts, OSINT |
| `cloud.md` | Kubernetes, S3/MinIO, cloud metadata |

## Multi-flag / multi-stage

- Keep a `stages.md` in `/work`: stage id, what proves it, evidence path.
- Never mark a stage done on a guess — attach the command and its output.
- Reuse artifacts across stages; a leak found for stage 1 is usually the key
  for stage 2.
- If a stage looks impossible, record *why* with evidence before pivoting.
