(* par721: URL host IDNA / domain-to-ASCII vs opencode v2.6.6.
   Original basis (read as text only):
   packages/core/src/plugin/provider/opencode.ts normalizeServer
   is `new URL(input)`, http(s) only, origin + pathname; the
   WHATWG URL host parser behind it runs domain-to-ASCII
   (UTS #46 nontransitional) on a non-bracketed host before the
   ends-in-a-number IPv4 check. The replica kept a literal or
   percent-encoded non-ASCII host in its written spelling
   (lib/connect.ml comment, docs/GAP-AUDIT.md "URL IDNA").

   Fixed in Connect.domain_to_ascii, wired into
   Connect.normalize_server:
   - percent-decoded, UTF-8-decoded host; UTS #46 mapping
     subset (case fold incl. final sigma and dotted capital I,
     fullwidth forms and ideographic/fullwidth dots to ASCII,
     soft hyphen / variation selectors dropped, deviation
     characters sharp s and final sigma kept);
   - RFC 3492 punycode per non-ASCII label behind xn--;
     ASCII labels, empty labels and a trailing dot stand;
   - an xn-- label must be a real A-label (decodes to a
     non-ASCII label that maps to itself and re-encodes to the
     same spelling), anything else fails;
   - forbidden domain code points, disallowed code points
     (replacement character, C1, bidi controls, noncharacters)
     and an empty result fail;
   - the IPv4 ends-in-a-number check then reads the ASCII
     result, so fullwidth digits form an IPv4 address and a
     punycode label before a numeric label fails.
   Remaining subset: full UTS #46 mapping/disallowed tables
   and NFC composition (a combining sequence encodes as
   written). *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par721: " ^ name)

let () =
  let norm input =
    match Connect.normalize_server input with
    | Ok value -> value
    | Error message -> "ERROR: " ^ message
  in
  let invalid = "ERROR: Invalid OpenCode server URL: Invalid URL" in
  (* punycode labels *)
  check "bucher label"
    (norm "https://b\195\188cher.de/console"
     = "https://xn--bcher-kva.de/console");
  check "uppercase non-ascii folds"
    (norm "https://B\195\156CHER.DE" = "https://xn--bcher-kva.de");
  check "munchen"
    (norm "https://m\195\188nchen.de" = "https://xn--mnchen-3ya.de");
  check "japanese labels"
    (norm
       "https://\228\190\139\227\129\136.\227\131\134\227\130\185\227\131\136"
     = "https://xn--r8jz45g.xn--zckzah");
  check "snowman command"
    (norm "https://\226\152\131-\226\140\152.com"
     = "https://xn----dqo34k.com");
  check "emoji label"
    (norm "https://\240\159\146\169.com" = "https://xn--ls8h.com");
  check "sharp s deviation stands"
    (norm "https://fa\195\159.de" = "https://xn--fa-hia.de");
  check "capital sharp s folds to sharp s"
    (norm "https://\225\186\158.de" = "https://xn--zca.de");
  check "final sigma deviation stands"
    (norm
       "https://\206\178\207\140\206\187\206\191\207\130.com"
     = "https://xn--nxasmm1c.com");
  check "capital sigma maps medial, context-free"
    (norm
       "https://\206\146\206\140\206\155\206\159\206\163.COM"
     = "https://xn--nxasmq6b.com");
  check "capital sigma at host end maps medial"
    (norm "https://\206\159\206\163" = "https://xn--0xai");
  check "cyrillic labels"
    (norm
       "https://\208\156\208\190\209\129\208\186\208\178\208\176.\209\128\209\132"
     = "https://xn--80adxhks.xn--p1ai");
  check "dotted capital I expands"
    (norm "https://\196\176.com" = "https://xn--i-9bb.com");
  check "micro sign maps to mu"
    (norm "https://\194\181.com" = "https://xn--xxa.com");
  check "variation selector drops"
    (norm "https://\226\157\164\239\184\143.com"
     = "https://xn--qei.com");
  check "underscore basic stands in punycode"
    (norm "https://b\195\188cher_test.de"
     = "https://xn--bcher_test-9db.de");
  check "port and path survive"
    (norm "http://b\195\188cher.de:8080/console/"
     = "http://xn--bcher-kva.de:8080/console");
  (* percent-encoded host decodes before mapping *)
  check "percent-encoded utf8 host"
    (norm "https://%62%C3%BCcher.de" = "https://xn--bcher-kva.de");
  check "percent-encoded snowman"
    (norm "https://%E2%98%83.com" = "https://xn--n3h.com");
  (* mapping to ASCII *)
  check "fullwidth letters"
    (norm
       "https://\239\189\133\239\189\152\239\189\129\239\189\141\239\189\144\239\189\140\239\189\133.com"
     = "https://example.com");
  check "fullwidth first letter of punycode label"
    (norm "https://\239\189\130\195\188cher.de"
     = "https://xn--bcher-kva.de");
  check "ligature expands to ascii"
    (norm "https://\239\172\128er.de" = "https://ffer.de");
  check "ideographic dot separates"
    (norm "https://b\195\188cher\227\128\130de"
     = "https://xn--bcher-kva.de");
  check "fullwidth dot separates"
    (norm "https://b\195\188cher\239\188\142de"
     = "https://xn--bcher-kva.de");
  check "halfwidth dot separates"
    (norm "https://b\195\188cher\239\189\161de"
     = "https://xn--bcher-kva.de");
  check "fullwidth digits form ipv4"
    (norm "http://\239\188\145\239\188\146\239\188\151.\239\188\145"
     = "http://127.0.0.1");
  check "fullwidth slash is forbidden"
    (norm "https://example\239\188\143com" = invalid);
  check "fullwidth percent is forbidden"
    (norm "https://exam\239\188\133ple.com" = invalid);
  (* label shape stands *)
  check "trailing dot stands"
    (norm "https://b\195\188cher.de./console"
     = "https://xn--bcher-kva.de./console");
  check "empty label stands"
    (norm "https://b\195\188cher..de" = "https://xn--bcher-kva..de");
  check "leading dot stands"
    (norm "https://.b\195\188cher.de" = "https://.xn--bcher-kva.de");
  check "ascii host unchanged"
    (norm "https://exam_ple.com" = "https://exam_ple.com");
  (* already an A-label *)
  check "a-label stands"
    (norm "https://xn--bcher-kva.de" = "https://xn--bcher-kva.de");
  check "a-label uppercase folds"
    (norm "https://XN--BCHER-KVA.DE" = "https://xn--bcher-kva.de");
  check "a-label snowman stands"
    (norm "https://xn--n3h.com" = "https://xn--n3h.com");
  check "fake a-label empty suffix fails"
    (norm "https://xn--.com" = invalid);
  check "fake a-label control decode fails"
    (norm "https://xn--a.com" = invalid);
  check "fake a-label ascii decode fails"
    (norm "https://xn--abc-.com" = invalid);
  check "fake a-label non-ldh suffix fails"
    (norm "https://xn--bcher-kv!.com" = invalid);
  check "xn-- with non-ascii fails"
    (norm "https://xn--b\195\188cher.de" = invalid);
  (* disallowed / forbidden *)
  check "invalid utf8 percent fails"
    (norm "https://%ff.com" = invalid);
  check "replacement character fails"
    (norm "https://\239\191\189.com" = invalid);
  check "soft hyphen label drops to empty"
    (norm "https://\194\173.com" = "https://.com");
  check "punycode before numeric label fails"
    (norm "https://b\195\188cher.123" = invalid);
  (* domain_to_ascii direct *)
  check "empty domain fails" (Connect.domain_to_ascii "" = None);
  check "dot domain stands" (Connect.domain_to_ascii "." = Some ".");
  check "direct bucher"
    (Connect.domain_to_ascii "b\195\188cher.de"
     = Some "xn--bcher-kva.de");
  check "direct percent host"
    (Connect.domain_to_ascii "%62%C3%BCcher.de"
     = Some "xn--bcher-kva.de");
  print_endline "par721 ok"
