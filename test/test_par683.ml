(* par683: dialogs/connect/model rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/cli-rs/crates/ui/src/lib.rs terminal_text,
   crates/cli/src/commands/{auth,models}.rs,
   crates/tui/src/dialogs/{model,free_models,variant,
   integration/mod,integration/form}.rs, ui/src/toast.rs;
   recent test_par675.ml / test_par679.ml checked first).

   Gap fixed: `auth list` (default format) and `models` printed
   integration names, account labels and provider/model ids
   raw. The original runs the whole joined output through
   terminal_text -- ansi-regex sequences stripped, C0/C1
   controls and DEL removed except tab/newline -- after the
   padding and the sort have read the raw text, so a label or
   a configured model id carrying an escape (an OSC 52
   clipboard write, say) reached the terminal here. The JSON
   auth list is not terminal_text'd in the original and stays
   as it was. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par683: " ^ name)

let esc = "\027"

(* --- terminal_text: the ui/src/lib.rs cases --- *)

let () =
  check "osc clipboard stripped"
    (Auth_models.terminal_text ("x" ^ esc ^ "]52;c;cHduZWQ=\007y") = "xy");
  check "c1 osc text stays, controls go"
    (Auth_models.terminal_text "x\u{009d}52;c;cHduZWQ=\u{009c}y"
     = "x52;c;cHduZWQ=y");
  check "csi colour stripped"
    (Auth_models.terminal_text (esc ^ "[31mred" ^ esc ^ "[0m") = "red");
  check "controls go, tab and newline stay"
    (Auth_models.terminal_text "a\r\nb\tc\008d\127e\u{0085}f" = "a\nb\tcdef");
  check "lone escape goes, spaces stay"
    (Auth_models.terminal_text ("lone " ^ esc ^ " escape") = "lone  escape");
  check "plain text untouched"
    (Auth_models.terminal_text "plain text\n\twith \u{2713} unicode"
     = "plain text\n\twith \u{2713} unicode")

(* --- terminal_text: regex preference edges --- *)

let () =
  (* OSC ends at ST (ESC \) and at U+009C, not only BEL *)
  check "osc st terminator"
    (Auth_models.terminal_text ("a" ^ esc ^ "]0;title" ^ esc ^ "\\b") = "ab");
  check "osc c1 terminator"
    (Auth_models.terminal_text ("a" ^ esc ^ "]0;title\u{009c}b") = "ab");
  (* an OSC with no terminator falls back to the second
     alternative: intermediates ] and the final f go, the rest
     stays *)
  check "unterminated osc falls back"
    (Auth_models.terminal_text (esc ^ "]foo") = "oo");
  (* params are \d{1,4} ([;:] \d{0,4})*: a bare ESC 7 m is one
     sequence, and a fifth digit is the final, leaving the m *)
  check "bare escape params eat the final"
    (Auth_models.terminal_text (esc ^ "7m") = "");
  check "fifth digit is the final"
    (Auth_models.terminal_text (esc ^ "[12345m") = "m");
  check "semicolon params"
    (Auth_models.terminal_text (esc ^ "[1;31mred") = "red");
  check "empty param after semicolon"
    (Auth_models.terminal_text (esc ^ "[1;mred") = "red");
  (* > is a final, not an intermediate or a param start *)
  check "private marker is the final"
    (Auth_models.terminal_text (esc ^ "[>4;2m") = "4;2m");
  (* ! starts no sequence: the ESC alone goes as a control *)
  check "soft reset stays but for the escape"
    (Auth_models.terminal_text (esc ^ "[!p") = "[!p");
  (* charset designate and the C1 CSI *)
  check "charset designate stripped"
    (Auth_models.terminal_text (esc ^ "(Btext") = "text");
  check "c1 csi stripped"
    (Auth_models.terminal_text "\u{009b}31mred" = "red");
  (* o, p, v, x, z and Q are not finals *)
  check "non-final letters stay"
    (Auth_models.terminal_text (esc ^ "[o" ^ esc ^ "[Q") = "[o[Q")

(* --- auth list: padding reads the raw name, then the whole
   output is cleaned (commands/auth.rs list) --- *)

let integration name label =
  {
    Auth_models.id = "acme";
    name;
    connections =
      [
        Auth_models.Credential_connection
          {
            id = "cred";
            label;
            method_name = "key";
            status = None;
            identity = None;
          };
      ];
  }

let () =
  (* the name is 11 UTF-16 units raw, so the column is 13 wide
     and two pad spaces survive the strip *)
  check "auth list strips escapes after padding"
    (Auth_models.auth_list_output ~format:Auth_models.Default
       [ integration (esc ^ "[31mAl" ^ esc ^ "[0m") "work" ]
     = "Al  work" ^ String.make 24 ' ' ^ "stored\n");
  check "auth list strips osc in label"
    (Auth_models.auth_list_output ~format:Auth_models.Default
       [ integration "Acme" (esc ^ "]52;c;cHduZWQ=\007work") ]
     = "Acme  work" ^ String.make 8 ' ' ^ "stored\n");
  check "auth list empty stays"
    (Auth_models.auth_list_output ~format:Auth_models.Default []
     = "No authenticated integrations\n");
  (* JSON is pretty-printed only: the escape is JSON-escaped,
     not stripped *)
  let json =
    Auth_models.auth_list_output ~format:Auth_models.Json
      [ integration (esc ^ "[31mAl") "work" ]
  in
  check "auth list json keeps the escape escaped"
    (let needle = "\\u001b[31mAl" in
     let rec go i =
       i + String.length needle <= String.length json
       && (String.sub json i (String.length needle) = needle || go (i + 1))
     in
     go 0)

(* --- models: sorted raw, joined, then cleaned
   (commands/models.rs) --- *)

let () =
  check "models strips escapes in ids"
    (Auth_models.models_output
       [
         { Auth_models.provider_id = "beta"; id = "slow" };
         { Auth_models.provider_id = "acme"; id = esc ^ "[31mfast" ^ esc ^ "[0m" };
       ]
     = "acme/fast\nbeta/slow\n");
  check "models osc in provider id"
    (Auth_models.models_output
       [
         {
           Auth_models.provider_id = esc ^ "]52;c;cHduZWQ=\007acme";
           id = "fast";
         };
       ]
     = "acme/fast\n");
  (* tab and newline in an id survive terminal_text *)
  check "models tab and newline survive"
    (Auth_models.models_output
       [ { Auth_models.provider_id = "acme"; id = "a\tb\nc" } ]
     = "acme/a\tb\nc\n");
  check "models empty stays silent" (Auth_models.models_output [] = "")
