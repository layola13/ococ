(* Phase 276: sqlite <-> duck conversion for the
   body-differential local preparation.  Kept out of
   Duck_cli so the standalone [duck] daemon binary does
   not pull Sqlite_file (about 1 MiB of text; measured
   daemon idle VmHWM +300KiB, over the 5248KiB budget)
   into its resident set: [register] hooks the commands
   into Duck_cli only from the opencode binary, whose
   process already carries Sqlite_file.  Both directions
   refuse an existing destination and print counts (and
   skipped table names/reasons) only, never cell
   content. *)

module D = Duck_db

let error_exit message =
  prerr_endline ("Error: " ^ message);
  1

let classified_exit (e : D.classified_error) =
  error_exit e.message

let import_sqlite src dst =
  if Sys.file_exists dst then
    error_exit ("import-sqlite target exists, refusing to clobber: " ^ dst)
  else
    match Sqlite_file.import_to_duck_classified src with
    | Error e -> classified_exit e
    | Ok (db, report) -> (
        match D.save_classified db dst with
        | Error e -> classified_exit e
        | Ok () ->
            let rows =
              List.fold_left (fun acc (_, n) -> acc + n) 0
                report.Sqlite_file.ir_imported
            in
            Printf.printf
              "import-sqlite tables=%d rows=%d float_cells=%d \
               shadow_tables=%d skipped=%d\n%!"
              (List.length report.Sqlite_file.ir_imported) rows
              report.Sqlite_file.ir_float_cells
              (List.length report.Sqlite_file.ir_shadow_tables)
              (List.length report.Sqlite_file.ir_skipped);
            List.iter
              (fun (name, reason) ->
                Printf.printf "skipped %s: %s\n%!" name reason)
              report.Sqlite_file.ir_skipped;
            0)

let export_sqlite src dst schema_from =
  if Sys.file_exists dst then
    error_exit ("export-sqlite target exists, refusing to clobber: " ^ dst)
  else
    match D.load_classified src with
    | Error e -> classified_exit e
    | Ok db -> (
        let options =
          match schema_from with
          | None -> Ok Sqlite_file.no_write_options
          | Some schema_path ->
              Result.map fst
                (Sqlite_file.write_options_of_sqlite_file_classified
                   schema_path)
        in
        match options with
        | Error e -> classified_exit e
        | Ok options -> (
            match
              Sqlite_file.write_sqlite_file_with_options_classified
                db options dst
            with
            | Error e -> classified_exit e
            | Ok report ->
                Printf.printf
                  "export-sqlite tables=%d rows=%d indexes=%d \
                   blob_cells=%d\n%!"
                  report.Sqlite_file.wr_tables
                  report.Sqlite_file.wr_rows
                  report.Sqlite_file.wr_indexes
                  report.Sqlite_file.wr_blob_cells;
                0))


let register () =
  Duck_cli.convert_hook :=
    Some
      (fun command args ->
        match (command, args) with
        | "import-sqlite", [ src; dst ] ->
            Some (import_sqlite src dst)
        | "export-sqlite", [ src; dst ] ->
            Some (export_sqlite src dst None)
        | "export-sqlite", [ src; dst; "--schema-from"; schema ] ->
            Some (export_sqlite src dst (Some schema))
        | _ -> None)
