(* par727: YAML timestamp timezone normalization (GAP-AUDIT
   Remaining B, YAML edges). Frontmatter is gray-matter over
   js-yaml 3.x (core/src/config/markdown.ts): a timestamp scalar
   is a Date built with Date.UTC, serialized to JSON as its ISO
   string. Before this, the replica kept the raw text shape: an
   explicit +05:00 offset stayed unconverted, a fraction kept
   every digit, HH:MM without seconds counted as a timestamp,
   and one-digit month/day/hour forms stayed strings. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("par727: " ^ name)

(* The JSON form of one frontmatter field, as agent/server-seed
   surfaces expose it. *)
let field_json value =
  match
    Instructions.parse_markdown
      ("---\nname: x\nwhen: " ^ value ^ "\n---\nB\n")
  with
  | Some (frontmatter, _) -> (
      match List.assoc_opt "when" frontmatter.Instructions.fields with
      | Some parsed -> (
          match Instructions.yaml_to_json parsed with
          | Json.String text -> Some text
          | _ -> None)
      | None -> None)
  | None -> None

let skill_name value =
  match
    Instructions.parse_skill_file ~directory:"/skills"
      ~filepath:"/skills/alpha/SKILL.md"
      ("---\nname: " ^ value ^ "\ndescription: d\n---\nB\n")
  with
  | Instructions.Parsed skill -> Some skill.name
  | Instructions.Skipped_markdown | Instructions.Skipped_frontmatter -> None

let () =
  (* date only and plain UTC forms *)
  check "date only" (field_json "2026-12-20" = Some "2026-12-20T00:00:00.000Z");
  check "no timezone is UTC"
    (field_json "2026-12-20T12:34:56" = Some "2026-12-20T12:34:56.000Z");
  check "Z" (field_json "2026-12-20T12:34:56Z" = Some "2026-12-20T12:34:56.000Z");
  check "lowercase t, space separator"
    (field_json "2026-12-20t12:34:56" = Some "2026-12-20T12:34:56.000Z"
    && field_json "2026-12-20 12:34:56" = Some "2026-12-20T12:34:56.000Z");
  (* explicit offsets are subtracted, crossing day/year edges *)
  check "positive offset"
    (field_json "2026-01-01T12:00:00+05:00" = Some "2026-01-01T07:00:00.000Z");
  check "negative offset crosses year"
    (field_json "2026-12-31T23:30:00-02:00" = Some "2027-01-01T01:30:00.000Z");
  check "offset without minutes, spaces before it"
    (field_json "2026-01-01T12:00:00 +5" = Some "2026-01-01T07:00:00.000Z");
  check "offset minutes roll over"
    (field_json "2026-01-01T12:00:00+00:90" = Some "2026-01-01T10:30:00.000Z");
  (* fraction truncates/right-pads to milliseconds *)
  check "fraction truncated"
    (field_json "2026-01-01T00:00:00.123456Z"
    = Some "2026-01-01T00:00:00.123Z");
  check "fraction padded"
    (field_json "2026-01-01T00:00:00.5Z" = Some "2026-01-01T00:00:00.500Z");
  check "empty fraction"
    (field_json "2026-01-01T00:00:00.Z" = Some "2026-01-01T00:00:00.000Z");
  (* one-or-two-digit month/day/hour in the timestamp form *)
  check "single digit fields"
    (field_json "2026-1-5T3:04:05Z" = Some "2026-01-05T03:04:05.000Z");
  (* Date.UTC rollover and the 0-99 year mapping *)
  check "month 13 rolls over"
    (field_json "2026-13-01" = Some "2027-01-01T00:00:00.000Z");
  check "day 32 rolls over"
    (field_json "2026-01-32T00:00:00Z" = Some "2026-02-01T00:00:00.000Z");
  check "hour 25 rolls over"
    (field_json "2026-01-01T25:00:00Z" = Some "2026-01-02T01:00:00.000Z");
  check "year 99 is 1999"
    (field_json "0099-06-15" = Some "1999-06-15T00:00:00.000Z");
  check "year 100 stays"
    (field_json "0100-06-15" = Some "0100-06-15T00:00:00.000Z");
  (* not timestamps: seconds are required, the date-only form
     needs two-digit month/day, lowercase z is not a timezone *)
  check "no seconds stays string"
    (field_json "2026-12-20T12:34" = Some "2026-12-20T12:34");
  check "single digit date only stays string"
    (field_json "2026-1-5" = Some "2026-1-5");
  check "lowercase z stays string"
    (field_json "2026-12-20T12:34:56z" = Some "2026-12-20T12:34:56z");
  check "trailing junk stays string"
    (field_json "2026-12-20T12:34:56Zx" = Some "2026-12-20T12:34:56Zx");
  (* a timestamp name is a Date, so the skill is skipped; the
     no-seconds form is a string name again *)
  check "offset timestamp name skipped"
    (skill_name "2026-01-01T12:00:00+05:00" = None);
  check "single digit timestamp name skipped"
    (skill_name "2026-1-5T3:04:05Z" = None);
  check "no-seconds name kept"
    (skill_name "2026-12-20T12:34" = Some "2026-12-20T12:34");
  (* explicit !!timestamp constructs from a quoted scalar too,
     and unresolvable text is a parse error (skill skipped) *)
  check "quoted !!timestamp"
    (field_json "!!timestamp \"2026-01-01T12:00:00+05:00\""
    = Some "2026-01-01T07:00:00.000Z");
  check "bad !!timestamp skipped"
    (skill_name "!!timestamp \"not a date\"" = None);
  print_endline "par727 ok"
