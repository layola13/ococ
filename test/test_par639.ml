(* par639: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/tui/src/dialogs/{model,free_models,
   variant,go_upsell}.rs, dialogs/integration/{mod,form}.rs,
   crates/ui/src/form.rs;
   packages/tui/src/component/dialog-{model,model-free,variant,
   integration,go-upsell}.tsx, model-options.tsx).

   Gap fixed: the Go connect form answer kept a null default.
   dialogs/go_upsell.rs start_oauth reads the device form's
   fields as JSON and filters `field["type"] != "external" &&
   !field["default"].is_null()` before collecting into the
   answer map, so a field whose default is JSON null answers
   nothing -- like a missing default, and a later null-default
   field of a repeated key does not erase an earlier default.
   The replica only dropped external and defaultless fields,
   so a null default rode into the oauth connect answer (and
   a lone null default made an answer where the original
   sends none).

   Probes pin the neighbouring edges of that filter: false,
   0, "" and [] defaults are not null and still answer, an
   object or number-array default answers as the original's
   FormValue::Unknown, and a key whose first field is
   null-default takes its position from its first surviving
   field. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par639: " ^ name)

let field key field_type default =
  Auth_login.form_field ~key ?default field_type

let () =
  check "null default alone answers nothing"
    (Connect.go_form_answer [ field "org" "string" (Some Json.Null) ]
     = None);
  check "later null default does not erase the earlier default"
    (Connect.go_form_answer
       [
         field "server" "string" (Some (Json.String "kept"));
         field "server" "string" (Some Json.Null);
       ]
     = Some [ ("server", Json.String "kept") ]);
  check "null first field leaves position to first surviving field"
    (Connect.go_form_answer
       [
         field "server" "string" (Some Json.Null);
         field "org" "string" (Some (Json.String "acme"));
         field "server" "string" (Some (Json.String "second"));
       ]
     = Some
         [
           ("org", Json.String "acme");
           ("server", Json.String "second");
         ]);
  check "external null default still answers nothing"
    (Connect.go_form_answer
       [ field "link" "external" (Some Json.Null) ]
     = None);
  check "falsy defaults are not null and still answer"
    (Connect.go_form_answer
       [
         field "flag" "boolean" (Some (Json.Bool false));
         field "count" "number" (Some (Json.Number "0"));
         field "note" "string" (Some (Json.String ""));
         field "tags" "multiselect" (Some (Json.Array []));
       ]
     = Some
         [
           ("flag", Json.Bool false);
           ("count", Json.Number "0");
           ("note", Json.String "");
           ("tags", Json.Array []);
         ]);
  check "object and number-array defaults answer as unknown values"
    (Connect.go_form_answer
       [
         field "meta" "string"
           (Some (Json.Object [ ("a", Json.Number "1") ]));
         field "ids" "multiselect"
           (Some (Json.Array [ Json.Number "1"; Json.Number "2" ]));
       ]
     = Some
         [
           ("meta", Json.Object [ ("a", Json.Number "1") ]);
           ("ids", Json.Array [ Json.Number "1"; Json.Number "2" ]);
         ])
