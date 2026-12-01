# Forensics

1. `file`, `exiftool`, `binwalk -e`, `strings -el`, `hashdeep` for quick wins.
2. PCAP: protocol hierarchy (`tshark -q -z io,phs`), then follow streams;
   carve objects (`tshark --export-objects`). Repair broken captures with
   `pcapfix` first.
3. Memory: `vol -f <dump> windows.info` / `linux.bash`, then processes,
   network, and file scan in that order.
4. Disk: `mmls` → `fls -r` → `icat` for deleted files; timeline last.
5. Office/PDF: `oleid`/`olevba`, `pdfinfo`/`pdftotext`, `qpdf`.
6. Build a timeline before drawing conclusions; correlate sessions, not one
   packet.

## Rules

- A flag-looking string in a capture may be a decoy; check who sent it and when.
- Use magic bytes, not the extension.
- Extract before analysing; keep the raw image and a hash.
