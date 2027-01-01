(* par770: serve hg vcs.get / vcs.status / vcs.diff.
   Original (read-only text, ~/workspace/opencode, clone 2.5.1 vs
   aligned 2.6.6): core/plugin/vcs/hg.ts adapter -- info is
   {branch:{current, default:"default"}} (core/vcs.ts adds
   provider:"hg"); status is diffAgainst(undefined,{context:0})
   mapped to FileStatus rows; diff working ignores an explicit
   base, committed or branch+base fails DiffError "The Mercurial
   provider does not support committed reviews or explicit bases"
   (handlers/vcs.ts maps it to 503 ServiceUnavailableError
   service "vcs"), branch on default / no ancestor is [], branch
   otherwise diffs against ancestor(., default). hg status codes
   A/? are added, R/! deleted, else modified; ? patches are
   synthesized from the file, ! patches from hg cat, both via
   vcs/patch.ts addPatch/deletePatch; rows sort by file and
   counts come from countPatch. No base() on the hg adapter, so
   vcs.base is null. Commands run from the worktree root with
   the requested directory as pathspec scope.
   The true gap: ococ returned [] for every hg status/diff and
   omitted branch.default in vcs.get. hg is not installed here,
   so a fake hg shim on PATH pins the parsing; failures are
   collected so the red count shows. *)
open Ocaml_opencode_lib

let total = ref 0
let failures = ref []

let check name cond =
  incr total;
  if not cond then failures := name :: !failures

let write_file path content =
  let oc = open_out path in
  output_string oc content;
  close_out oc

let read_file path =
  let ic = open_in path in
  let text = really_input_string ic (in_channel_length ic) in
  close_in ic;
  text

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i = i + n <= h && (String.sub haystack i n = needle || go (i + 1)) in
  n = 0 || go 0

let () =
  let root = Filename.temp_file "par770root" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let repo = Filename.concat root "repo" in
  Unix.mkdir repo 0o755;
  Unix.mkdir (Filename.concat repo ".hg") 0o755;
  let sub = Filename.concat repo "sub" in
  Unix.mkdir sub 0o755;
  write_file (Filename.concat repo "new.txt") "hello\nworld\n";
  let bin = Filename.concat root "bin" in
  Unix.mkdir bin 0o755;
  let log = Filename.concat root "hg.log" in
  write_file log "";
  let shim =
    {|#!/bin/sh
if [ "$1" = "--cwd" ]; then cd "$2" || exit 1; shift 2; fi
printf '%s|%s\n' "$PWD" "$*" >> "$HG_FAKE_LOG"
if [ "$HG_FAKE_FAIL" = "1" ]; then exit 1; fi
case "$1" in
  branch) printf '%s\n' "${HG_FAKE_BRANCH:-default}" ;;
  status)
    if [ "$HG_FAKE_EMPTY" = "1" ]; then exit 0; fi
    case "$*" in
      *--rev*) printf 'M keep.txt\0' ;;
      *) printf 'M keep.txt\0! gone.txt\0? new.txt\0A added.txt\0R removed.txt\0' ;;
    esac ;;
  diff)
    if [ "$HG_FAKE_EMPTY" = "1" ]; then exit 0; fi
    case "$*" in
      *"-r "*)
        printf 'diff --git a/keep.txt b/keep.txt\n--- a/keep.txt\n+++ b/keep.txt\n@@ -1,1 +1,2 @@\n one\n+two\n' ;;
      *)
        printf 'diff --git a/keep.txt b/keep.txt\n--- a/keep.txt\n+++ b/keep.txt\n@@ -1,2 +1,2 @@\n one\n-two\n+three\n'
        printf 'diff --git a/added.txt b/added.txt\n--- /dev/null\n+++ b/added.txt\n@@ -0,0 +1,2 @@\n+a\n+b\n'
        printf 'diff --git a/removed.txt b/removed.txt\n--- a/removed.txt\n+++ /dev/null\n@@ -1,1 +0,0 @@\n-x\n' ;;
    esac ;;
  cat) printf 'bye\n' ;;
  log)
    if [ "$HG_FAKE_NOANCESTOR" = "1" ]; then exit 1; fi
    printf 'abc123\n' ;;
esac
|}
  in
  let hg_path = Filename.concat bin "hg" in
  write_file hg_path shim;
  Unix.chmod hg_path 0o755;
  Unix.putenv "HG_FAKE_LOG" log;
  Unix.putenv "PATH"
    (bin ^ ":" ^ Option.value (Sys.getenv_opt "PATH") ~default:"");
  let store = Session_store.create_store () in
  let make_ctx directory =
    Server_gap.default_state.Server_gap.directory <- directory;
    Server_handlers.make_context ~directory ~project_id:"proj_770"
      ~version:"2.6.6" store
  in
  let call ctx path =
    let request =
      match
        Http_server.parse_request
          (Printf.sprintf
             "GET %s HTTP/1.1\r\nhost: localhost\r\ncontent-length: 0\r\n\r\n"
             path)
      with
      | Ok request -> request
      | Error message -> failwith message
    in
    Http_server.handle ~handler:(Server_handlers.handler ctx) request
  in
  let data_of body =
    match Json.parse body with
    | Ok json -> Json.find "data" json
    | Error _ -> None
  in
  let rows_of body =
    match data_of body with
    | Some (Json.Array items) -> items
    | _ -> []
  in
  let field item name =
    match Json.find name item with
    | Some (Json.String value) -> value
    | Some (Json.Number value) -> value
    | _ -> "<missing>"
  in
  let summarize body =
    rows_of body
    |> List.map (fun item ->
           Printf.sprintf "%s:%s:+%s:-%s" (field item "file")
             (field item "status") (field item "additions")
             (field item "deletions"))
    |> String.concat ","
  in
  let ctx = make_ctx repo in
  (* vcs.get: provider hg, branch current+default, field order. *)
  Unix.putenv "HG_FAKE_BRANCH" "feature";
  let r = call ctx "/api/vcs" in
  check
    (Printf.sprintf "vcs.get hg (got %d %s)" r.status r.body)
    (r.status = 200
     && contains r.body
          "\"provider\":\"hg\",\"branch\":{\"current\":\"feature\",\"default\":\"default\"}");
  (* vcs.status: sorted rows, synthesized ?/! counts, context 0. *)
  write_file log "";
  let r = call ctx "/api/vcs/status" in
  check
    (Printf.sprintf "vcs.status hg rows (got %d %s)" r.status
       (summarize r.body))
    (r.status = 200
     && summarize r.body
        = "added.txt:added:+2:-0,gone.txt:deleted:+0:-1,keep.txt:modified:+1:-1,new.txt:added:+2:-0,removed.txt:deleted:+0:-1");
  check "status diff context 0"
    (contains (read_file log) "diff --git --unified 0");
  (* vcs.diff working: chunk patches pass through, ?/! synthesized. *)
  let r = call ctx "/api/vcs/diff?mode=working" in
  let patches =
    rows_of r.body
    |> List.map (fun item -> (field item "file", field item "patch"))
  in
  check
    (Printf.sprintf "vcs.diff working rows (got %d %s)" r.status
       (summarize r.body))
    (r.status = 200
     && summarize r.body
        = "added.txt:added:+2:-0,gone.txt:deleted:+0:-1,keep.txt:modified:+1:-1,new.txt:added:+2:-0,removed.txt:deleted:+0:-1");
  check "diff keep patch chunk"
    (match List.assoc_opt "keep.txt" patches with
     | Some patch -> contains patch "-two\n+three\n"
     | None -> false);
  check "diff new synthesized addPatch"
    (match List.assoc_opt "new.txt" patches with
     | Some patch ->
         contains patch "Index: new.txt\n"
         && contains patch "@@ -0,0 +1,2 @@\n+hello\n+world\n"
     | None -> false);
  check "diff gone synthesized deletePatch"
    (match List.assoc_opt "gone.txt" patches with
     | Some patch -> contains patch "@@ -1,1 +0,0 @@\n-bye\n"
     | None -> false);
  (* working + explicit base: base ignored, still 200. *)
  let r = call ctx "/api/vcs/diff?mode=working&base=release" in
  check
    (Printf.sprintf "diff working+base ignored (got %d)" r.status)
    (r.status = 200 && List.length (rows_of r.body) = 5);
  (* context forwarded to hg diff --unified. *)
  write_file log "";
  let _ = call ctx "/api/vcs/diff?mode=working&context=1" in
  check "diff context forwarded"
    (contains (read_file log) "diff --git --unified 1");
  (* committed and branch+base: 503 with the original message. *)
  let expect_unsupported name path =
    let r = call ctx path in
    check
      (Printf.sprintf "%s (got %d %s)" name r.status r.body)
      (r.status = 503
       && contains r.body "\"_tag\":\"ServiceUnavailableError\""
       && contains r.body
            "\"message\":\"The Mercurial provider does not support committed reviews or explicit bases\",\"service\":\"vcs\"")
  in
  expect_unsupported "diff committed 503" "/api/vcs/diff?mode=committed";
  expect_unsupported "diff branch+base 503"
    "/api/vcs/diff?mode=branch&base=release";
  (* branch on feature: diff against ancestor. *)
  let r = call ctx "/api/vcs/diff?mode=branch" in
  check
    (Printf.sprintf "diff branch ancestor rows (got %d %s)" r.status
       (summarize r.body))
    (r.status = 200 && summarize r.body = "keep.txt:modified:+1:-0");
  check "diff branch ancestor rev used"
    (contains (read_file log) "status -0 --rev abc123"
     && contains (read_file log) "-r abc123");
  (* branch on default: []. *)
  Unix.putenv "HG_FAKE_BRANCH" "default";
  let r = call ctx "/api/vcs/diff?mode=branch" in
  check
    (Printf.sprintf "diff branch default empty (got %d %s)" r.status r.body)
    (r.status = 200 && rows_of r.body = []);
  (* feature but no ancestor: []. *)
  Unix.putenv "HG_FAKE_BRANCH" "feature";
  Unix.putenv "HG_FAKE_NOANCESTOR" "1";
  let r = call ctx "/api/vcs/diff?mode=branch" in
  check
    (Printf.sprintf "diff branch no ancestor empty (got %d %s)" r.status
       r.body)
    (r.status = 200 && rows_of r.body = []);
  Unix.putenv "HG_FAKE_NOANCESTOR" "0";
  (* vcs.base: hg adapter has no base, null. *)
  let r = call ctx "/api/vcs/base" in
  check
    (Printf.sprintf "vcs.base hg null (got %d %s)" r.status r.body)
    (r.status = 200 && data_of r.body = Some Json.Null);
  (* empty hg status: status/diff []. *)
  Unix.putenv "HG_FAKE_EMPTY" "1";
  let r = call ctx "/api/vcs/status" in
  check "status empty" (r.status = 200 && rows_of r.body = []);
  let r = call ctx "/api/vcs/diff?mode=working" in
  check "diff working empty" (r.status = 200 && rows_of r.body = []);
  Unix.putenv "HG_FAKE_EMPTY" "0";
  (* hg failure: info keeps default, status/diff degrade to []. *)
  Unix.putenv "HG_FAKE_FAIL" "1";
  let r = call ctx "/api/vcs" in
  check
    (Printf.sprintf "vcs.get hg fail keeps default (got %d %s)" r.status
       r.body)
    (r.status = 200
     && contains r.body "\"branch\":{\"default\":\"default\"}");
  let r = call ctx "/api/vcs/status" in
  check "status hg fail empty" (r.status = 200 && rows_of r.body = []);
  let r = call ctx "/api/vcs/diff?mode=working" in
  check "diff hg fail empty" (r.status = 200 && rows_of r.body = []);
  Unix.putenv "HG_FAKE_FAIL" "0";
  (* subdirectory: commands run from root, scope is the subdir. *)
  write_file log "";
  let sub_ctx = make_ctx sub in
  let r = call sub_ctx "/api/vcs/status" in
  check
    (Printf.sprintf "status subdir rows (got %d %s)" r.status
       (summarize r.body))
    (r.status = 200 && List.length (rows_of r.body) = 5);
  check "status subdir cwd+scope"
    (contains (read_file log) (repo ^ "|status -0 sub"));
  if !failures <> [] then begin
    Printf.eprintf "test_par770: %d/%d failed\n" (List.length !failures)
      !total;
    List.iter (fun name -> Printf.eprintf "  FAIL %s\n" name)
      (List.rev !failures);
    exit 1
  end;
  Printf.printf "test_par770 ok (%d checks)\n" !total
