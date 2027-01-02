(* Fake injected snapshot for probe/differential (NOT the oracle
   726-line table): gzip of a 1234-byte fake document, mirrored
   byte-for-byte on the Rattle side via injection. *)
let raw_length = 1234

let gzip_base64 =
  String.concat ""
    [
      "H4sIAAAAAAACA6tWyi9IzUssyFSyUjLWM9QzUNJRysxLy1eyqlYqySzJSQWKpyVmpyrV1nJVj6odVTuqdlTtoFYLAEgLdC/SBAAA";
    ]
