(* par657: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli/src/mini.ts mergeInput and its cli-rs twin
   packages/cli-rs/crates/mini/src/stdin.rs merge_input).

   Gap fixed: Mini.merge_input truthiness-filtered only the
   piped side.  The original filters both sides
   (if (!prompt) return piped || undefined; cli-rs filters
   empty on both), so an empty --prompt "" merged to Some ""
   alone and appended a trailing blank line ("piped\n")
   beside piped stdin, where the original yields None and
   "piped" respectively.  The probes below pin the full
   merge table, including that whitespace-only sides are
   kept verbatim (emptiness is the only filter, no trim). *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par657: " ^ name)

let () =
  let merge = Mini.merge_input in
  (* the gap: an empty --prompt is no prompt at all *)
  check "empty prompt alone" (merge None (Some "") = None);
  check "empty prompt beside piped"
    (merge (Some "piped") (Some "") = Some "piped");
  check "both empty" (merge (Some "") (Some "") = None);
  (* the rest of the table, unchanged *)
  check "neither" (merge None None = None);
  check "empty piped alone" (merge (Some "") None = None);
  check "prompt alone" (merge None (Some "prompt") = Some "prompt");
  check "piped alone" (merge (Some "piped") None = Some "piped");
  check "empty piped beside prompt"
    (merge (Some "") (Some "prompt") = Some "prompt");
  check "both present join on a newline"
    (merge (Some "piped") (Some "prompt") = Some "piped\nprompt");
  (* whitespace is content: no trimming on either side *)
  check "space prompt kept" (merge None (Some " ") = Some " ");
  check "space piped kept" (merge (Some " ") None = Some " ");
  check "space sides join verbatim"
    (merge (Some " ") (Some " ") = Some " \n ");
  check "trailing newline in piped kept"
    (merge (Some "piped\n") (Some "prompt") = Some "piped\n\nprompt")
