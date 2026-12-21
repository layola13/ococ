(* Narrow face of lib/ai_freeform.ml: the format type only,
   verbatim. *)

type format =
  | Text of string option (* field *)
  | Lark of { grammar : string; field : string option }
  | Regex of { pattern : string; field : string option }
