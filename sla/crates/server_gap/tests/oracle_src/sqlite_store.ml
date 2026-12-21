(* Face for Sqlite_store: token handle + asset_row shape; the real
   store lands with the persistence stage. *)

type t = { token : int }

type asset_row = { asset_id : string }
