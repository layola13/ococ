(* Fake snapshot for probe/differential: gzip of "WEB" x3384 =
   10152 bytes, matching the real Web_shell_snapshot.raw_length
   so the Rattle side (real ported table + fake gunzip host
   returning the same pattern) mirrors this oracle stub. *)
let raw_length = 10152

let gzip_base64 =
  String.concat ""
    [
      "H4sIAAAAAAACA+3CMQkAAAwDMG+Faqh/J1OxLyFrpqqqqqqqqqqqqv48CqomTagnAAA=";
    ]
