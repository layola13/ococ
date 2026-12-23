(* par678: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run:
   packages/tui/src/prompt/{history,stash,parse,
   reference-completion,attachment}.ts/tsx,
   component/prompt/{index,autocomplete}.tsx,
   cli-rs/crates/local/src/jsonl.rs parse_prompt/parse_stash).

   Gap fixed: a stash prompt written with "files":null kept the
   null key through every rewrite.  parsePromptInfo rebuilds the
   prompt as {...prompt, files: prompt.files?.map(...)}, so a
   null (or absent) files reads back undefined and
   JSON.stringify omits the key; the replica's
   normalize_stash_prompt left the null in place, so the file
   never converged to the original shape (and a later
   deep-equal remove against a row the original TUI rewrote
   would miss).  The null files key is now dropped; every other
   null field still rides through untouched, as in the
   original.  The editor-context subsystem and the composer
   draft media strip remain the known gaps recorded earlier.
   The rest pins edge semantics probed in this lane. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par678: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

(* --- prompt/stash.tsx parsePromptStash + history.tsx
   parsePromptInfo: only the files key is rebuilt --- *)

let () =
  let stash =
    Tui_data.parse_stash
      (String.concat "\n"
         [
           {|{"prompt":{"text":"null files","pasted":[],"files":null},"timestamp":1,"extra":true}|};
           {|{"prompt":{"text":"absent files","pasted":[],"agents":null,"future":{"x":1}},"timestamp":2}|};
           {|{"prompt":{"text":"empty files","pasted":[],"files":[]},"timestamp":3}|};
         ]
      ^ "\n")
  in
  check "stash null files entry kept"
    (List.map (fun (e : Tui_screens.stash_entry) -> e.text) stash
     = [ "null files"; "absent files"; "empty files" ]);
  let serialized = Tui_data.serialize_stash stash in
  check "stash null files key dropped"
    (not (contains serialized {|"files":null|}));
  check "stash absent files stays absent"
    (contains serialized {|"text":"absent files","pasted":[],"agents":null|});
  check "stash other null fields ride through"
    (contains serialized {|"agents":null|});
  check "stash unknown prompt field kept"
    (contains serialized {|"future":{"x":1}|});
  check "stash unknown top-level field dropped"
    (not (contains serialized {|"extra"|}));
  check "stash empty files array kept"
    (contains serialized {|"text":"empty files","pasted":[],"files":[]|});
  (* the entry rebuilds as {prompt, timestamp} in that order,
     whatever order the line was written in *)
  let stash =
    Tui_data.parse_stash
      {|{"timestamp":7,"prompt":{"text":"order","pasted":[]}}|}
  in
  check "stash entry field order"
    (Tui_data.serialize_stash stash
     = {|{"prompt":{"text":"order","pasted":[]},"timestamp":7}|} ^ "\n")

(* --- prompt/parse.ts + reference-completion.ts: a doubled hash
   before the line range --- *)

let () =
  (* parseFileLineRange reads the last hash: "a##3" is base "a#"
     with line 3, and mentionSearchBase then sheds that bare
     trailing hash too, so the file search itself is for "a"
     while the inserted part still carries the #3 suffix *)
  let parsed = Tui_util.parse_file_line_range "a##3" in
  check "double hash base" (parsed.base = "a#");
  check "double hash range" (parsed.line_range = Some (3., Some 3.));
  check "double hash search base"
    (Tui_input.mention_search_base "a##3" = "a");
  let file =
    Tui_input.completion_option ~kind:Tui_input.OFile
      ~display:"a.ts" "a.ts"
  in
  (match Tui_input.with_line_range "a##3" [ file ] with
   | [ shown ] ->
       check "double hash inserted suffix" (shown.value = "a.ts#3")
   | _ -> failwith "par678: double hash inserted suffix");
  (* a range whose end is written 0 is open-ended, not line 0:
     Number("0") >= start fails for any positive start *)
  let parsed = Tui_util.parse_file_line_range "a.ts#3-0" in
  check "zero end is open" (parsed.line_range = Some (3., None))

(* --- prompt/history.tsx persistablePrompt media regex:
   ^data:((?:video|image)/[^;,]+);base64, --- *)

let () =
  check "media uri comma before semicolon"
    (Prompt_attach.data_media_uri "data:image/png,foo;base64,AA=="
     = None);
  check "media uri uppercase scheme"
    (Prompt_attach.data_media_uri "DATA:image/png;base64,AA==" = None);
  check "media uri subtype slash"
    (Prompt_attach.data_media_uri "data:image/a/b;base64,AA=="
     = Some ("image/a/b", "AA=="));
  check "media uri empty payload"
    (Prompt_attach.data_media_uri "data:video/mp4;base64,"
     = Some ("video/mp4", ""))
