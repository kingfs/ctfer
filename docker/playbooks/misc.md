# Misc

## Encoding chains

- Try `chepy`, `ctf-fingerprints`, or a short Python loop before guessing.
- Peel one layer at a time and keep intermediate values.
- A decoded string that looks like the answer still needs a verifier.

## Jails

- Python: enumerate builtins, imports, `__subclasses__`, audit hooks.
- Bash: test quoting, globbing, expansion, `$IFS`, newline handling.
- Identify the filter first; bypass with one character class at a time.

## Games / VMs

- Map the state machine and the win condition before playing.
- For a VM: dump bytecode and write a disassembler (see `reverse.md`).

## AI artefacts

- Treat weights/prompts as data: inspect the format, tokenizer, decision
  boundary.
- Confidence is not proof; verify against the checker.

## OSINT

- Public sources only; record URL and timestamp for every claim.
- Start from unambiguous landmarks, then verify with a second source.
