# Web

1. Fingerprint: `httpx -td`, `whatweb`, response headers, favicon hash.
2. Read before fuzzing: `robots.txt`, `/.git/`, source maps, `/actuator`,
   `/config` (Gradio), `.env`, backup archives.
3. Map the app with `katana` + a browser (`playwright`), then `ffuf` on
   directories and `arjun` on parameters. Keep fuzzing bounded and late.
4. Pick the vulnerability class from the *feature*, not from a scanner:
   file upload → traversal / polyglot; template render → SSTI (`sstimap`);
   URL fetch → SSRF (`ssrfmap`, blind via `interactsh-client`);
   serialized cookie → deserialization (`ysoserial`, `phpggc`, `fickling`).
5. Parse differences: duplicate keys, case, unicode normalization, content-type,
   proxy vs app. Vary one encoding at a time.
6. Confirm impact with a minimal, reproducible request. Keep the raw request and
   response in `/work/notes/`.

## Auth and sessions

- Decode and verify JWTs (`jwt_tool`); check `alg`, `kid`, key confusion.
- Check whether authorization is enforced server-side or only in the UI.
- Reuse one cookie jar (`curl -c/-b`) across a chain instead of re-logging in.

## Source-assisted

- `semgrep` / `ast-grep` for sinks and routes; read the sink before the entry.
- `gitleaks` for secrets; check `.git` objects and source maps.
- `js-beautify` before reading a bundled front end.
