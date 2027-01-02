#!/usr/bin/env python3
# Generate mime_oracle.inc / mime_rattle.inc from one case
# table (same cases, same order, same labels) for slice24.
# Entry points: oracle mime_run, rattle mime_run().
# Driver helpers: p label s(hex) / pi label i / pb label b;
# oracle s is string, rattle s is &[u8].
import base64
import pathlib

here = pathlib.Path(__file__).resolve().parent
cases = []  # (kind, bytes) or (kind, (bytes, bytes))


def add(kind, arg):
    cases.append((kind, arg))


def ftyp(brand, compat=(), size=32, minor=b"\0\0\0\0"):
    hdr = size.to_bytes(4, "big") + b"ftyp" + brand + minor
    return hdr + b"".join(compat)


PNG = b"\x89PNG\r\n\x1a\n"
JPEG = b"\xff\xd8\xff\xe0" + b"\0" * 12
MARKER = b"%\x80\x81\x82\x83"

# --- detect_media_type: basics + cross corpus ---
corpus = [
    b"", b"a", b"hello world\n", b"\0", PNG, PNG[:7], PNG + b"extra",
    JPEG, b"\xff\xd8", b"\xff\xd8\x00", b"GIF8", b"GIF87a", b"GIF89a",
    b"GIF88a", b"GIF89", b"%PDF", b"%PDF-", b"%PDF-1.7", b"%PD",
    b"fLaC", b"fLa", b"FLAC", b"OggS\0", b"OggS\x01", b"ID3\x03\0\0",
    b"RIFF\0\0\0\0WEBP", b"RIFF\0\0\0\0WAVE", b"RIFF\0\0\0\0AVI ",
    b"RIFF\0\0\0\0XXXX", b"FORM\0\0\0\0AIFF", b"FORM\0\0\0\0AIFC",
    b"FORM\0\0\0\0XXXX", b"\x1a\x45\xdf\xa3", ftyp(b"avif"),
    ftyp(b"isom", [b"isom", b"iso2"]), ftyp(b"M4A "), ftyp(b"qt  "),
    b"BM" + b"\0" * 16, b"\xff\xfb\x90\0", b"\xff\xf1\x50\0",
    b"\x01\x02\x03\x04", "héllo\n".encode(), b"\xc3\xa9",
]
for payload in corpus:
    add("dmt", payload)
    add("dm", payload)
    add("det", payload)

# --- ftyp brands / compatible scan bounds ---
for brand in [b"avif", b"avis", b"AVIF", b"heic", b"heix", b"hevc",
              b"hevx", b"heif", b"mif1", b"msf1", b"qt  ", b"qt\0\0",
              b"M4A ", b"m4a ", b"M4V ", b"isom", b"iso2", b"mp42",
              b"zzzz", b"avif", b"    ", b"\0\0\0\0"]:
    add("dmt", ftyp(brand))
    add("dm", ftyp(brand))
for brand in [b"mif1", b"msf1", b"isom", b"heic"]:
    for compat in [[b"avif"], [b"avis"], [b"xxxx", b"avif"],
                   [b"heic", b"mif1"], [b"AVIF"], [b"avif", b"avis"]]:
        add("dmt", ftyp(brand, compat))
# box_size sweep: compatible slot in/out of the box
for size in [0, 1, 8, 15, 16, 17, 19, 20, 21, 23, 24, 32, 100,
             2**31 - 1, 2**32 - 1]:
    add("dmt", ftyp(b"mif1", [b"avif"], size=size))
    add("dmt", ftyp(b"mif1", [b"xxxx", b"avis"], size=size))
# truncation sweep with huge box_size
full = ftyp(b"mif1", [b"xxxx", b"avif"], size=2**32 - 1)
for n in range(0, len(full) + 1):
    add("dmt", full[:n])
# compatible slot position sweep, box exactly covering / excluding
for k in range(7):
    compat = [b"xxxx"] * k + [b"avif"]
    add("dmt", ftyp(b"mif1", compat, size=16 + 4 * (k + 1)))
    add("dmt", ftyp(b"mif1", compat, size=16 + 4 * k))
    add("dmt", ftyp(b"msf1", compat, size=1000))
# minor version is not a compatible slot
add("dmt", ftyp(b"mif1", [b"heic"], minor=b"avif"))
add("dmt", ftyp(b"mif1", [], minor=b"avis"))

# --- RIFF / FORM ---
for form in [b"WEBP", b"WAVE", b"AVI ", b"AVI\0", b"XXXX", b"webp",
             b"wave", b"AIFF", b"ftyp"]:
    add("dmt", b"RIFF\0\0\0\0" + form)
    add("dm", b"RIFF\0\0\0\0" + form)
    add("dmt", b"FORM\0\0\0\0" + form)
    add("dm", b"FORM\0\0\0\0" + form)
for n in range(0, 14):
    add("dmt", b"RIFF\0\0\0\0WEBP"[:n])
    add("dmt", b"FORM\0\0\0\0AIFF"[:n])
add("dmt", b"RIFFftypavif")   # RIFF unknown: None, no fallthrough
add("dmt", b"FORMftypavif")   # FORM unknown: falls through to ftyp
add("dm", b"RIFFftypavif")
add("dm", b"FORMftypavif")

# --- EBML matroska window (ascii 4..64) ---
def ebml_at(off, needle=b"\x42\x82\x88matroska", total=80):
    b = bytearray(total)
    b[0:4] = b"\x1a\x45\xdf\xa3"
    b[off:off + len(needle)] = needle
    return bytes(b)

for off in range(0, 62):
    add("dmt", ebml_at(off))
for needle in [b"\x42\x82\x88matrosk", b"\x42\x82\x88Matroska",
               b"\x42\x82\x84webm", b"matroska", b"\x42\x82\x88matroskaX"]:
    add("dmt", ebml_at(10, needle))
add("dm", ebml_at(53))
add("dm", ebml_at(54))

# --- ID3 version bounds ---
for v in [0, 1, 2, 3, 4, 5, 6, 127, 255]:
    add("dmt", b"ID3" + bytes([v]) + b"\0\0\0\0")
    add("dm", b"ID3" + bytes([v]) + b"\0\0\0\0")
for n in range(0, 6):
    add("dmt", b"ID3\x03\0"[:n])
add("dmt", b"id3\x03\0\0")
add("dmt", b"ID4\x03\0\0")

# --- AAC vs MPEG layer: b1 sweep x b2 variants ---
for b1 in range(0xe0, 0x100):
    for b2 in [0x00, 0x0c, 0xf0, 0x1c]:
        add("dmt", bytes([0xff, b1, b2]))
for b1 in [0x00, 0x40, 0x80, 0xc0, 0xd8, 0xdf]:
    add("dmt", bytes([0xff, b1, 0x00]))
add("dmt", b"\xff\xfb")
add("dmt", b"\xff")
add("dm", b"\xff\xf1\x50\0")
add("dm", b"\xff\xfb\x90\0")

# --- Ogg theora offset ---
def ogg_at(off, total=64):
    b = bytearray(total)
    b[0:5] = b"OggS\0"
    b[off:off + 7] = b"\x80theora"
    return bytes(b)

for off in range(20, 37):
    add("dmt", ogg_at(off))
for n in [5, 27, 28, 34, 35, 36]:
    add("dmt", ogg_at(28)[:n])
add("dm", ogg_at(28))
add("dm", ogg_at(27))

# --- BMP dib / pixels ---
def bmp(dib, pixels, length=18):
    b = bytearray(length)
    if length >= 2:
        b[0:2] = b"BM"
    if length >= 18:
        b[10:14] = pixels.to_bytes(4, "little")
        b[14:18] = dib.to_bytes(4, "little")
    return bytes(b)

for dib in [0, 11, 12, 13, 16, 40, 52, 56, 64, 108, 124, 125, 2**32 - 1]:
    add("dm", bmp(dib, 14 + dib if dib < 2**31 else 2**32 - 1))
    add("dm", bmp(dib, 13 + dib if dib < 2**31 else 0))
    add("dm", bmp(dib, 0))
    add("dm", bmp(dib, 2**32 - 1))
for n in range(0, 20):
    add("dm", bmp(40, 54, 32)[:n])
add("dm", b"BM" + b"\0" * 8 + (54).to_bytes(4, "little")
    + (40).to_bytes(4, "little") + b"pixels")
add("dmt", bmp(40, 54))  # BMP is detect_media-only

# --- GIF exactness in detect_media ---
for sig in [b"GIF87a", b"GIF89a", b"GIF88a", b"GIF87", b"GIF89",
            b"GIF8", b"gif89a", b"GIF89A", b"GIF87aX"]:
    add("dm", sig)
    add("det", sig)

# --- embedded PDF ---
add("dm", b"junk text\n%PDF-1.7\n" + MARKER + b"\0\x01\x02binary")
add("dm", b"junk\n%PDF-1.7\n" + MARKER)  # marker bytes: invalid UTF-8
add("dm", b"junk\n%PDF-1.7\n%\xc3\xa9\xc3\xa9")  # whole sample is text
add("dm", b"junk\n%PDF-1.7\n%\xc3\xa9\xc3\xa9\0bin")
add("dm", b"junk\n%PDF-1.7\nplain\0binary")
add("dm", b"junk\n%PDF-1.7\n%\x80\x81\x82A\0bin")
add("dm", b"junk\n%PDF-1.7 \x0b\x0c\t\r\n" + MARKER + b"\0bin")
add("dm", b"junk\n%PDF-12.7\n" + MARKER + b"\0bin")
add("dm", b"junk\n%PDF-1.x\n" + MARKER + b"\0bin")
add("dm", b"junk\n%PDF-x.7\n" + MARKER + b"\0bin")
add("dm", b"\0junk\n%PDF-1.7\n" + MARKER + b"\0bin")
add("dm", b"\x01" * 10 + b"ab\n%PDF-1.7\n" + MARKER + b"\0bin")
add("dm", b"junk %PDF-1.7 no marker %PDF-2.0\n" + MARKER + b"\0bin")
add("dm", b"%PDF-1.7\n" + MARKER + b"\0bin")  # at 0: plain PDF branch
for p in [1, 10, 100, 1000, 1005, 1010, 1011, 1012, 1015, 1016, 1020]:
    add("dm", b"a" * p + b"%PDF-1.7" + MARKER + b"\0bin")
    add("dm", b"a" * p + b"%PDF-1.7\n" + MARKER + b"\0bin")
# whitespace run pushing marker past head edge
for ws in [0, 1, 5, 10, 20]:
    add("dm", b"a" * 1000 + b"%PDF-1.7" + b" " * ws + MARKER + b"\0bin")
for digit in b"0123456789":
    add("dm", b"j\n%PDF-" + bytes([digit]) + b"." + bytes([digit])
        + b"\n" + MARKER + b"\0bin")

# --- is_text: UTF-8 shapes ---
utf8_cases = [
    b"", b"hello", b"a\0b", b"\0", b"tab\t nl\n vt\x0b ff\x0c cr\r",
    b"del\x7f", b"esc\x1b[0m", b"\xc3\xa9", b"\xc2\x80", b"\xdf\xbf",
    b"\xc0\x80", b"\xc1\xbf", b"\xc2", b"\xc2A", b"\xc2\x7f",
    b"\xe2\x82\xac", b"\xe0\xa0\x80", b"\xe0\x80\x80", b"\xe0\x80",
    b"\xe0", b"\xed\xa0\x80", b"\xed\xbf\xbf", b"\xed\x9f\xbf",
    b"\xed\xa0", b"\xee\x80\x80", b"\xef\xbf\xbd",
    b"\xf0\x9f\x98\x80", b"\xf0\x90\x80\x80", b"\xf0\x80\x80\x80",
    b"\xf0\x80\x80", b"\xf0\x80", b"\xf0", b"\xf4\x8f\xbf\xbf",
    b"\xf4\x90\x80\x80", b"\xf4\x90\x80", b"\xf5\x80\x80\x80",
    b"\xf8\x88\x80\x80\x80", b"\x80", b"\xbf", b"\xff", b"\xfe",
    b"a\xc3\xa9b", b"abc\xe2\x82", b"a\xe2A\x82", b"\xe2\x82A",
    b"ok \xf0\x9f\x98", b"bad \xf0\x9fA\x80", b"\xc3\xa9" * 20,
]
for payload in utf8_cases:
    add("ist", payload)
    add("det", payload)
# truncation cuts of a 4-byte sequence after ascii
for n in range(0, 6):
    add("ist", b"xy" + b"\xf0\x9f\x98\x80"[:n])
    add("ist", b"xy" + b"\xed\xa0\x80"[:n])
# control-byte ratio sweep
for controls in range(0, 13):
    for letters in [0, 1, 3, 7, 10, 20, 70]:
        if controls + letters == 0:
            continue
        add("ist", b"\x01" * controls + b"a" * letters)
# each byte 0..32 as the control candidate, padded
for code in range(0, 33):
    add("ist", bytes([code]) * 4 + b"aaaaaa")
    add("ist", bytes([code]) * 10)
add("ist", b"\x7f" * 10)

# --- extension_media_type: full table + path shapes ---
EXTS = ["png", "jpg", "jpeg", "gif", "webp", "avif", "heic", "heif",
        "pdf", "mp4", "mov", "webm", "mkv", "avi", "mp3", "m4a",
        "wav", "ogg", "flac", "aac", "aif", "aiff", "txt", "md", "csv"]
for e in EXTS:
    add("ext", f"file.{e}".encode())
    add("ext", f"file.{e.upper()}".encode())
    add("ext", e.encode())
    add("ext", f".{e}".encode())
for path in [b"a.tar.gz", b"a.", b".", b"", b"a.png ", b" a.png",
             b"dir.name/file", b"dir/a.b/c", b"a.p ng", b"a.unknown",
             b"/x/y.PDF", b"a.png/x", b"a..png", b".hidden", b"a.png.",
             b"a.PnG", b"..", b"...png", b"a.png\x00", b"\xff.png",
             b"a.\xffpng", b"C:\\x\\y.MP4", b"noext", b"a.b/c.png"]:
    add("ext", path)

# --- file_media_type combos ---
for payload, path in [(PNG, b"a.txt"), (b"junk", b"a.png"),
                      (b"RIFF\0\0\0\0XXXX", b"a.txt"),
                      (ftyp(b"avif"), b"a.mp4"), (b"\0", b"a.zzz"),
                      (b"GIF8xx", b"a.gif"), (b"%PDF", b"a.bin"),
                      (b"", b"png"), (b"ID3\x03\0", b"a.wav")]:
    add("fmt", (payload, path))

# --- essence / media_type_extension ---
for mime in [b"Application/PDF; name=a.pdf", b" text/plain ",
             b"\x0btext/plain", b"text/plain\x0c", b"\t\n\r text/html \r\n",
             b"text/plain;charset=utf-8", b";x", b"", b"  ", b"A/B;C=D;E",
             b"IMAGE/PNG", b"audio/mp3 ; x", b"no-slash", b"\xff\xfe/x"]:
    add("ess", mime)
TYPES = [b"image/png", b"image/jpeg", b"image/gif", b"image/webp",
         b"image/avif", b"image/heic", b"image/heif", b"application/pdf",
         b"video/mp4", b"video/quicktime", b"video/webm",
         b"video/x-matroska", b"video/x-msvideo", b"audio/mpeg",
         b"audio/mp4", b"audio/wav", b"audio/ogg", b"audio/flac",
         b"audio/aac", b"audio/aiff", b"text/plain", b"text/markdown",
         b"text/csv", b"audio/mp3", b"audio/m4a", b"audio/x-m4a",
         b"audio/webm", b"audio/wave", b"audio/x-wav", b"audio/x-flac",
         b"image/bmp", b"application/octet-stream", b"video/ogg",
         b"video/x-flv", b"", b"unknown/type"]
for t in TYPES:
    add("mte", t)
    add("mte", b" " + t.upper() + b" ; x=1")
    add("istx", t)
add("mte", b"\x0baudio/mp3")
add("mte", b"audio/mp3\x0c")

# --- is_textual suffix bounds ---
for mime in [b"", b"text/", b"text", b"text/plain", b"Text/plain",
             b"text/plain; charset=x", b"application/json",
             b"application/json; x", b"application/jsonx", b"+json",
             b"x+json", b"a/b+json", b"json", b"application/xml",
             b"+xml", b"x+xml", b"xml", b"application/javascript",
             b"application/x-javascript", b"application/JavaScript",
             b"textx/plain", b"xtext/plain", b"application/ld+json",
             b"image/svg+xml", b"+JSON", b"+XML"]:
    add("istx", mime)

# --- base64 validity / decode (regression surface) ---
for value in [b"", b"aGk=", b"aGk", b"aGVsbG8=", b"aGVsbG8", b"====",
              b"a===", b"ab==", b"abc=", b"abcd", b"abcde", b"a b c d",
              b"aGVs bG8=", b"aGVs\nbG8=", b"\x0baGVsbG8=\x0c",
              b"!!!!", b"ab=c", b"ab==cd", b"+/+/", b"  ", b"YQ==",
              b"YQ", b"YWI=", b"YWJj"]:
    add("ivb", value)
    add("vb", value)
    add("dec", value)

# --- detect_media_from_base64 ---
def b64(payload):
    return base64.b64encode(payload)

for payload in [PNG, JPEG, b"GIF89a" + b"\0" * 10, b"GIF88a" + b"\0" * 10,
                b"%PDF-1.7\n" + MARKER, b"hello world", ogg_at(28),
                ogg_at(27), bmp(40, 54, 32), ftyp(b"avif"), ftyp(b"mif1", [b"avif"]),
                ebml_at(10), ebml_at(40), ebml_at(53), b"ID3\x03\0\0",
                b"\xff\xfb\x90\0", b"fLaC" + b"\0" * 8]:
    add("b64", b64(payload))
    add("b64", b64(payload)[:8])
for value in [b"", b"a", b"ab", b"abc", b"abcd", b"abcde", b"abcdef",
              b"abcdefg", b"abcdefgh", b"    ", b"iVBORw0KGgo=",
              b"iVBO Rw0K\nGgo=", b"!!!!", b"====", b"aGk=", b"/9j/4A=="]:
    add("b64", value)
for spaces in [0, 1, 10, 80, 90, 95, 96, 97, 150, 200, 240, 250, 255, 256, 300]:
    add("b64", b" " * spaces + b"iVBORw0KGgo=")
# whitespace inside first 64 pulls later chars into the head
add("b64", b"iVBO" + b" " * 70 + b"Rw0KGgo=")
add("b64", b"iVBORw0KGgo=" + b" " * 100 + b"AAAA")
# long payload: only first 64 chars / 48 bytes are sniffed
add("b64", b64(b"\0" * 60 + PNG))
add("b64", b64(ebml_at(37, total=64)))
add("b64", b64(ebml_at(38, total=64)))

# ---------- emit ----------
def esc(data):
    out = []
    for byte in data:
        ch = chr(byte)
        if ch == '"':
            out.append('\\"')
        elif ch == "\\":
            out.append("\\\\")
        elif 0x20 <= byte < 0x7f:
            out.append(ch)
        else:
            out.append("\\x%02x" % byte)
    return '"' + "".join(out) + '"'


oracle_lines = []
rattle_lines = []
counters = {}

for kind, arg in cases:
    counters[kind] = counters.get(kind, 0) + 1
    label = f"mime.{kind}.{counters[kind]}"
    if kind == "fmt":
        payload, path = arg
        oracle_lines.append(
            f'  p "{label}" (mime_opt (Mime.file_media_type '
            f"{esc(payload)} {esc(path)}));")
        rattle_lines.append(
            f'    p("{label}", &mime_opt(&crate::mime::file_media_type('
            f"b{esc(payload)}, b{esc(path)})));")
    elif kind in ("dmt", "dm", "b64"):
        fn = {"dmt": "detect_media_type", "dm": "detect_media",
              "b64": "detect_media_from_base64"}[kind]
        oracle_lines.append(
            f'  p "{label}" (mime_opt (Mime.{fn} {esc(arg)}));')
        rattle_lines.append(
            f'    p("{label}", &mime_opt(&crate::mime::{fn}(b{esc(arg)})));')
    elif kind in ("ext", "mte"):
        fn = {"ext": "extension_media_type",
              "mte": "media_type_extension"}[kind]
        oracle_lines.append(
            f'  p "{label}" (mime_opt (Mime.{fn} {esc(arg)}));')
        rattle_lines.append(
            f'    p("{label}", &mime_opt(&crate::mime::{fn}(b{esc(arg)})));')
    elif kind in ("det", "ess", "dec"):
        fn = {"det": "detect", "ess": "essence", "dec": "base64_decode"}[kind]
        oracle_lines.append(f'  p "{label}" (Mime.{fn} {esc(arg)});')
        rattle_lines.append(
            f'    p("{label}", &crate::mime::{fn}(b{esc(arg)}));')
    elif kind in ("ist", "istx", "ivb", "vb"):
        fn = {"ist": "is_text", "istx": "is_textual",
              "ivb": "is_valid_base64", "vb": "valid_base64"}[kind]
        oracle_lines.append(f'  pb "{label}" (Mime.{fn} {esc(arg)});')
        rattle_lines.append(
            f'    pb("{label}", crate::mime::{fn}(b{esc(arg)}));')
    else:
        raise ValueError(kind)

oracle = """(* Slice24 scenario fragment: mime (full module).
   Spliced into oracle_main24.ml after p/pi/pb helpers
   (p label string prints hex). Mirror of
   mime_rattle.inc; entry mime_run. Generated by
   mime_gen.py from one case table; do not hand-edit. *)

let mime_opt = function None -> "N:" | Some mime_s -> "S:" ^ mime_s

let mime_run () =
  pi "mime.extensions.count" (List.length Mime.extensions);
  List.iteri
    (fun mime_i (mime_k, mime_v) ->
      p ("mime.extensions." ^ string_of_int mime_i) (mime_k ^ "=" ^ mime_v))
    Mime.extensions;
  pi "mime.aliases.count" (List.length Mime.extension_aliases);
  List.iteri
    (fun mime_i (mime_k, mime_v) ->
      p ("mime.aliases." ^ string_of_int mime_i) (mime_k ^ "=" ^ mime_v))
    Mime.extension_aliases;
  pi "mime.audio_video.count" (List.length Mime.audio_video);
  List.iteri
    (fun mime_i mime_v ->
      p ("mime.audio_video." ^ string_of_int mime_i) mime_v)
    Mime.audio_video;
  for mime_i = 0 to 255 do
    pb ("mime.is_space." ^ string_of_int mime_i)
      (Mime.is_space (Char.chr mime_i))
  done;
""" + "\n".join(oracle_lines) + "\n  ()\n"

rattle = """// Slice24 scenario fragment: mime (full module).
// Spliced into main24 after pub mod mime and the
// p/pi/pb/hex helpers (p label &[u8] prints hex).
// Mirror of mime_oracle.inc; entry mime_run(). All
// module references are crate::mime:: paths. Generated
// by diff24/mime_gen.py from one case table; do not
// hand-edit.

fn mime_opt(mime_o: &Option<Vec<u8>>) -> Vec<u8> {
    match mime_o {
        None => Vec::from(b"N:" as &[u8]),
        Some(mime_s) => {
            let mut mime_out = Vec::from(b"S:" as &[u8]);
            mime_out.extend_from_slice(mime_s);
            mime_out
        }
    }
}

fn mime_pair(mime_k: &[u8], mime_v: &[u8]) -> Vec<u8> {
    let mut mime_out = Vec::from(mime_k);
    mime_out.push(b'=');
    mime_out.extend_from_slice(mime_v);
    mime_out
}

fn mime_run() {
    let mime_extensions = crate::mime::extensions();
    pi("mime.extensions.count", mime_extensions.len() as i64);
    for (mime_i, (mime_k, mime_v)) in mime_extensions.iter().enumerate() {
        p(
            &format!("mime.extensions.{}", mime_i),
            &mime_pair(mime_k, mime_v),
        );
    }
    let mime_aliases = crate::mime::extension_aliases();
    pi("mime.aliases.count", mime_aliases.len() as i64);
    for (mime_i, (mime_k, mime_v)) in mime_aliases.iter().enumerate() {
        p(
            &format!("mime.aliases.{}", mime_i),
            &mime_pair(mime_k, mime_v),
        );
    }
    let mime_audio_video = crate::mime::audio_video();
    pi("mime.audio_video.count", mime_audio_video.len() as i64);
    for (mime_i, mime_v) in mime_audio_video.iter().enumerate() {
        p(&format!("mime.audio_video.{}", mime_i), mime_v);
    }
    let mut mime_i: i64 = 0;
    while mime_i <= 255 {
        pb(
            &format!("mime.is_space.{}", mime_i),
            crate::mime::is_space(mime_i as u8),
        );
        mime_i += 1;
    }
""" + "\n".join(rattle_lines) + "\n}\n"

(here / "mime_oracle.inc").write_text(oracle)
(here / "mime_rattle.inc").write_text(rattle)
table_lines = 3 + 25 + 7 + 15 + 256
print(f"cases={len(cases)} table_lines={table_lines} "
      f"total_lines={len(cases) + table_lines}")
print(counters)
