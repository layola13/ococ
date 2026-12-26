(* par744: package.json "module" field in plugin package
   resolution (GAP-AUDIT Remaining: module/browser fields
   unhandled).

   Original: plugin/src/host.ts resolve() hands entrypoint
   specifiers to resolveModule (util/src/runtime/import.bun.ts:
   Bun.resolveSync; the Node variant is import.meta.resolve).
   For a package without "exports", Bun's runtime resolver reads
   the legacy entrypoint fields in the order main, implicit
   index file, then module -- the runtime does not prefer the
   module field (that is bundler behavior), it only falls back
   to it. The "browser" field is a bundler/browser-target remap
   and is ignored at runtime in both string and object form.
   A declared main naming nothing stays missing (no fallback),
   as before; a module naming a directory resolves its index,
   and a module naming nothing is missing. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par744: " ^ name)

let mkdir path =
  let rec go path =
    if path <> "" && path <> "." && not (Sys.file_exists path) then begin
      go (Filename.dirname path);
      Unix.mkdir path 0o755
    end
  in
  go path

let write path content =
  mkdir (Filename.dirname path);
  Out_channel.with_open_bin path (fun channel ->
      Out_channel.output_string channel content)

(* An installed package root/node_modules/<name> with the given
   package.json and files; returns its resolved server entry. *)
let server_entry root name manifest files =
  let pkg = Filename.concat root ("node_modules/" ^ name) in
  write (Filename.concat pkg "package.json") manifest;
  List.iter (fun file -> write (Filename.concat pkg file) "export default {}") files;
  (Plugin.resolve_entrypoints ~name pkg).Plugin.server

let () =
  let root =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "par744-%d" (Unix.getpid ()))
  in
  mkdir root;
  let expect name root_name manifest files expected =
    let actual = server_entry root root_name manifest files in
    let expected =
      Option.map
        (Filename.concat
           (Filename.concat root ("node_modules/" ^ root_name)))
        expected
    in
    check name (actual = expected)
  in
  (* module only: the fallback entry, extension inferred *)
  expect "module only" "mod-only"
    {|{"name":"mod-only","module":"./dist/esm"}|}
    [ "dist/esm.mjs" ] (Some "dist/esm.mjs");
  (* main beats module at runtime *)
  expect "main beats module" "main-mod"
    {|{"name":"main-mod","main":"./cjs.js","module":"./esm.mjs"}|}
    [ "cjs.js"; "esm.mjs" ] (Some "cjs.js");
  (* an implicit index beats module too *)
  expect "index beats module" "index-mod"
    {|{"name":"index-mod","module":"./esm.mjs"}|}
    [ "index.js"; "esm.mjs" ] (Some "index.js");
  (* module naming a directory resolves its index *)
  expect "module directory" "mod-dir"
    {|{"name":"mod-dir","module":"./dist"}|}
    [ "dist/index.mjs" ] (Some "dist/index.mjs");
  (* module naming nothing is missing, no other fallback *)
  expect "module missing file" "mod-missing"
    {|{"name":"mod-missing","module":"./gone.mjs"}|}
    [ "other.js" ] None;
  (* declared main naming nothing stays missing even with module *)
  expect "main missing no fallback" "main-missing"
    {|{"name":"main-missing","main":"./gone.js","module":"./esm.mjs"}|}
    [ "esm.mjs" ] None;
  (* non-string / empty module counts as absent *)
  expect "module non-string" "mod-num"
    {|{"name":"mod-num","module":42}|} [ "other.js" ] None;
  expect "module empty" "mod-empty"
    {|{"name":"mod-empty","module":""}|} [ "other.js" ] None;
  (* browser is ignored at runtime, string and object forms *)
  expect "browser string ignored" "browser-str"
    {|{"name":"browser-str","browser":"./web.js"}|}
    [ "web.js" ] None;
  expect "browser object ignored" "browser-obj"
    {|{"name":"browser-obj","browser":{"./node.js":"./web.js"},"module":"./esm.mjs"}|}
    [ "node.js"; "web.js"; "esm.mjs" ] (Some "esm.mjs");
  (* exports still win over the legacy fields *)
  expect "exports beat module" "exp-mod"
    {|{"name":"exp-mod","module":"./esm.mjs","exports":{".":"./exp.js"}}|}
    [ "esm.mjs"; "exp.js" ] (Some "exp.js");
  print_endline "par744 ok"
