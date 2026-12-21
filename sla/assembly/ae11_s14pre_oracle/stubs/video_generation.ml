(* AE11-S14-PRE oracle stub: Video_generation.video_path copied
   verbatim from lib/video_generation.ml at e5af7620. *)
let video_path file index =
  if index = 0 then file
  else
    let windows =
      let len = String.length file in
      (len >= 3
       && ((file.[0] >= 'A' && file.[0] <= 'Z')
          || (file.[0] >= 'a' && file.[0] <= 'z'))
       && file.[1] = ':'
       && (file.[2] = '\\' || file.[2] = '/'))
      || (len >= 2 && file.[0] = '\\' && file.[1] = '\\')
      || (len >= 2 && file.[0] = '/' && file.[1] = '/')
    in
    let extension =
      if windows then
        (* path.win32.extname: last dot after last separator *)
        let rec last_sep i =
          if i < 0 then -1
          else if file.[i] = '\\' || file.[i] = '/' then i
          else last_sep (i - 1)
        in
        let sep = last_sep (String.length file - 1) in
        let base =
          String.sub file (sep + 1) (String.length file - sep - 1)
        in
        if base = "." || base = ".." then ""
        else
          match String.rindex_opt base '.' with
          | Some 0 -> ""
          | Some dot -> String.sub base dot (String.length base - dot)
          | None -> ""
      else Filename.extension file
    in
    String.sub file 0 (String.length file - String.length extension)
    ^ Printf.sprintf "-%d" index ^ extension

