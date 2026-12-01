# Crypto

1. Identify the primitive and the *modulus/field size* first.
2. Check the cheap families in order: small `e`, common modulus, Wiener,
   Fermat/close primes, shared prime, nonce reuse, low-entropy RNG.
3. Automate only after the family is identified (`RsaCtfTool`,
   `crypto-attacks`).
4. Lattices: `fpylll`; heavy algebra: `pari-gp`, `singular`, `python-flint`.
5. Verify the recovered plaintext is structured (padding OR the announced
   format).

## Oracles

- Identify what the oracle reveals and what it forbids.
- One query should test one bit of the secret; measure noise before scaling.
- A crypto service is still a service: state, rate limits and timeouts count.

## Classical / encoding

- Try the obvious decoders before writing a solver: base64/32/hex, Caesar,
  XOR, JWT, `chepy`.
- Keep intermediate values; a wrong layer usually produces non-printable text.
