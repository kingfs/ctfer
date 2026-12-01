# Stego

1. `pngcheck -v` / `zsteg` / `stegseek` (with the supplied wordlist).
2. Check LSB planes, appended data after EOF, EXIF, and the alpha channel.
3. Audio: spectrogram first (`sox ... spectrogram`), then LSB and channel
   differences.
4. Anything that looks like a QR: `zbarimg`, then re-render at higher scale.
5. Try both bit orders and channel orders on a small crop before the full image.

## Other carriers

- PDF: objects, streams, metadata, incremental updates.
- Archives: comment fields, duplicate names, extra bytes after the central
  directory.
- Video: frame differences, subtitles, container metadata.
