# Reverse

1. `file`, `readelf`/`objdump`, `strings`, then `r2 -A` for structure.
2. `decompile <binary> main` (Ghidra JSON) for readable C — cheap and precise.
   `disassemble <binary> <func>` when the C is ambiguous.
3. Windows PE: run under `wine`/`wine32` on amd64; .NET: `rea` or a
   `WITH_DOTNET=1` image (`monodis`/`ilspycmd`).
4. Dynamic: `gdb-gef` for native, `Frida`/`objection` for mobile.
5. If the check is a pure function of the input, try `angr` + `z3` before
   reversing the algorithm by hand.
6. Patch diffing: compare two binaries byte-by-byte; the patched check is the
   lead.

## VM / bytecode / wasm

- Find the dispatch loop: opcode fetch, table lookup, handler.
- Dump the opcode table and bytecode before inverting a check.
- wasm: list exports/imports, then decompile the checking function.

## Mobile

- `jadx`/`apktool` for Java/Kotlin; native libs go back to the native path.
- `androguard` for manifest, permissions and DEX structure.
- Dynamic instrumentation needs a `WITH_MOBILE=1` image (frida/adb).
