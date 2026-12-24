(* Bundled models.dev catalog snapshot: external file on
   lite-split-16M (see catalog_external.ml). The gzip snapshot
   bytes live in catalog.bin beside the binary, not embedded;
   raw_length is kept for shape checks/tests. *)

let raw_length = 10989488

let gzip_bytes () =
  Option.map
    (fun (ext : Catalog_external.t) -> ext.gzip_bytes)
    (Catalog_external.load ())
