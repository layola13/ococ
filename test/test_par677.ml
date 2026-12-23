(* par677: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   feature-plugins/sidebar/{todo,mcp,context,footer,limit}.tsx,
   util/{todo,usage-limits,diff,form}.ts,
   feature-plugins/system/diff-viewer{,-image,-file-menu}.tsx +
   diff-viewer-file-tree-utils.ts, mini/{form.shared,
   prompt.shared,session.shared,verbosity,turn-summary}.ts,
   routes/session/{sidebar,form}.tsx, core session/diff.ts,
   cli-rs acp elicitation.rs).

   Gap fixed: elicitation.rs CREDENTIAL is a Rust regex with
   (?i), whose unicode simple case folding matches U+017F
   (long s -> s) and U+212A (Kelvin -> k) inside the credential
   words. The replica ASCII-lowercased the bytes, so a form
   field titled "ſecret" or keyed "toKen" was elicited over ACP
   instead of being withheld as secret-collecting. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par677: " ^ name)

let () =
  let like = Form_elicitation.credential_like_text in
  check "long s secret" (like "your \u{17f}ecret");
  check "long s passphrase" (like "pa\u{17f}\u{17f}phrase");
  check "kelvin token" (like "to\u{212a}en");
  check "kelvin api key" (like "api_\u{212a}ey");
  check "kelvin private key" (like "private-\u{212a}ey");
  check "ascii still" (like "API Key" && like "Password");
  check "plain text" (not (like "your favourite colour"));
  check "substring still counts" (like "\u{17f}ecretary general");
  (* end to end: a question form whose only field is titled
     with a long-s secret is not elicited at all *)
  let field title =
    Json.Object
      [
        ("key", Json.String "answer");
        ("type", Json.String "string");
        ("title", Json.String title);
      ]
  in
  let schema title =
    Form_elicitation.requested_schema ~form_elicitation:true
      ~metadata:
        (Some (Json.Object [ ("kind", Json.String "question") ]))
      ~fields:[ field title ]
  in
  check "long s secret withheld" (schema "Your \u{17f}ecret" = None);
  check "kelvin token withheld" (schema "To\u{212a}en" = None);
  check "plain field elicited" (schema "Your name" <> None)
