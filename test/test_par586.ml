(* par586: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run:
   component/prompt/autocomplete.tsx expandDirectory,
   component/prompt/{index,metadata,move}.tsx,
   component/prompt/draft-stash.ts, prompt/{display,traits,parse,
   codec,content,part,attachment,mention,restore,
   directory-completion,directory-recents,
   reference-completion}.ts, routes/home.tsx,
   feature-plugins/home/footer.tsx).

   Gap fixed: expandDirectory strips one leading "@" from the
   trimmed (value ?? display) before either branch uses it --
   displayText.startsWith("@") ? displayText.slice(1) -- so a
   directory whose name itself starts with "@" (the /cd listing
   offers "@foo/" for it, and the @ file listing likewise)
   tab-expands to "foo/" in directory mode and "@foo/" in
   reference mode.  The replica kept the name's "@", expanding
   to "@foo/" under /cd (a different directory argument) and
   "@@foo/" as a mention.  Only one "@" is stripped, after the
   trimEnd, in both modes. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par586: " ^ name)

let expand mode index text value =
  let ac : Tui_input.autocomplete =
    {
      mode;
      index;
      query = "";
      options =
        [
          Tui_input.completion_option ~kind:Tui_input.OFile
            ~is_directory:true ~display:value value;
        ];
      selected = 0;
      failed = false;
      confirming = None;
    }
  in
  let state =
    { (Tui_input.of_text text) with autocomplete = Some ac }
  in
  let next, _ = Tui_input.autocomplete_complete state in
  next

let () =
  (* directory mode (/cd): the name's "@" goes, one only *)
  check "directory @-named dir"
    ((expand Tui_input.Directory 4 "/cd @f" "@foo/").text = "/cd foo/");
  check "directory @-named dir adds sep"
    ((expand Tui_input.Directory 4 "/cd @f" "@foo").text = "/cd foo/");
  check "directory double @ strips one"
    ((expand Tui_input.Directory 4 "/cd @f" "@@foo/").text = "/cd @foo/");
  check "directory trimEnd before strip"
    ((expand Tui_input.Directory 4 "/cd @f" "@foo  ").text = "/cd foo/");
  check "directory bare @ expands to sep"
    ((expand Tui_input.Directory 4 "/cd @" "@").text = "/cd /");
  check "directory plain dir unchanged"
    ((expand Tui_input.Directory 4 "/cd fo" "foo/").text = "/cd foo/");
  check "directory recent unchanged"
    ((expand Tui_input.Directory 4 "/cd ~" "~/foo").text = "/cd ~/foo/");

  (* reference mode (@ mention): strip, then the branch re-adds
     its own "@", so an @-named directory keeps exactly one *)
  check "reference @-named dir"
    ((expand Tui_input.Reference 0 "@@f" "@foo/").text = "@foo/");
  check "reference @-named dir adds slash"
    ((expand Tui_input.Reference 0 "@@f" "@foo").text = "@foo/");
  check "reference double @ strips one"
    ((expand Tui_input.Reference 0 "@@f" "@@foo/").text = "@@foo/");
  check "reference trimEnd before strip"
    ((expand Tui_input.Reference 0 "@@f" "@foo  ").text = "@foo/");
  check "reference alias unchanged"
    ((expand Tui_input.Reference 0 "@al" "alias").text = "@alias/");
  check "reference backslash unchanged"
    ((expand Tui_input.Reference 0 "@di" "dir\\").text = "@dir/");

  (* selection reset rides along in both modes *)
  let next = expand Tui_input.Directory 4 "/cd @f" "@foo/" in
  check "expand resets selection"
    (match next.autocomplete with
     | Some ac -> ac.selected = 0 && ac.confirming = None
     | None -> false)
