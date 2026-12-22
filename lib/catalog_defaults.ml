(* The desktop's embedded models.dev catalog snapshot. Kept out of
   Catalog_fetch so builds that pass their own [bundled] (the esp32
   host) never link the megabyte of Catalog_snapshot data. *)

let bundled () =
  Some (Catalog_fetch.Raw_gzip_base64 Catalog_snapshot.gzip_base64)
