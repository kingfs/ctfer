# Pwn

1. `checksec` + `file` + `strings`; note the libc version if shipped.
2. Run once to learn the I/O contract; then `gdb-gef` or `r2` for the bug.
3. Mitigations drive the technique:
   - no PIE + no canary → ret2text / ret2shellcode
   - canary → leak it via format string or partial overwrite
   - PIE → need a code leak first
   - full RELRO → GOT overwrite is out; target hooks/exit/malloc
4. Build the exploit with `pwntools`, keeping a `remote()`/`process()` switch.
5. If the input is parsed by a fuzzer-friendly parser, prefer
   `afl-fuzz`/`libFuzzer` over hand-guessing.
6. Pin the libc and loader (`pwninit`/`patchelf`) before trusting offsets.

## Heap

- Map alloc/free/edit/read; look for UAF, double free, off-by-one.
- Identify the allocator (`glibc` version) before choosing a technique.
- A leak is usually the first goal; do not tune an exploit without one.

## Format string / seccomp / kernel

- Format string: find the argument offset, then leak, then write.
- Seccomp: `seccomp-tools dump`; build a chain with only allowed syscalls.
- Kernel: identify the device/module, then the primitive and the bypass.
