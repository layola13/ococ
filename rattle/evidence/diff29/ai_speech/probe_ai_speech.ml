(* Probe: pin Ai_speech oracle semantics before the Rattle port.
   Compile beside verbatim json.ml + ai_speech.ml:
   ocamlc -w -a -o probe_ai_speech json.ml ai_speech.ml probe_ai_speech.ml *)
module A = Ai_speech

let hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let p l s = Printf.printf "%s %s\n" l (hex s)
let pi l i = Printf.printf "%s %d\n" l i
let pb l b = Printf.printf "%s %b\n" l b
let pf l f = p l (Int64.to_string (Int64.bits_of_float f))
let pfo l = function None -> p l "<none>" | Some f -> pf l f
let pio l = function
  | None -> p l "<none>"
  | Some i -> p l (string_of_int i)

let opt_s = function None -> "<none>" | Some s -> s
let opt_i = function None -> "<none>" | Some i -> string_of_int i

let pd l (d : A.described) =
  let info =
    match d.info with
    | None -> "<none>"
    | Some i ->
        String.concat "|"
          [ i.format; opt_s i.encoding; opt_i i.sample_rate;
            opt_i i.channels ]
  in
  p l (d.media_type ^ " :: " ^ info)

let pu l = function
  | None -> p l "<none>"
  | Some (u : A.unsupported) ->
      p l (String.concat "|" [ u.operation; u.provider; u.route ])

let pe l = function
  | None -> p l "<none>"
  | Some A.Provider_incomplete -> p l "Provider_incomplete"
  | Some (A.Invalid_output s) -> p l ("Invalid_output:" ^ s)
  | Some (A.Invalid_request s) -> p l ("Invalid_request:" ^ s)
  | Some (A.Content_filter s) -> p l ("Content_filter:" ^ s)

let pr l = function
  | None -> p l "<none>"
  | Some (r : A.record) ->
      let items =
        List.map
          (fun (i : A.timestamp_item) ->
            i.text ^ "@"
            ^ Int64.to_string (Int64.bits_of_float i.start_seconds)
            ^ ".."
            ^ Int64.to_string (Int64.bits_of_float i.end_seconds))
          r.items
      in
      p l (r.audio_base64 ^ " :: " ^ String.concat ";" items)

let () =
  (* mime_of_format *)
  List.iter
    (fun f -> p ("mime-" ^ f) (A.mime_of_format f))
    [ "wav"; "pcm"; "opus"; "aac"; "flac"; "mp3"; ""; "WAV"; "Mp3";
      "ogg"; "mulaw"; " wav"; "wav " ];
  (* describe_openai *)
  pd "oa-none-none" (A.describe_openai ~format:None ~native_format:None);
  pd "oa-wav-none"
    (A.describe_openai ~format:(Some "wav") ~native_format:None);
  pd "oa-pcm-none"
    (A.describe_openai ~format:(Some "pcm") ~native_format:None);
  pd "oa-wav-pcm"
    (A.describe_openai ~format:(Some "wav") ~native_format:(Some "pcm"));
  pd "oa-pcm-wav"
    (A.describe_openai ~format:(Some "pcm") ~native_format:(Some "wav"));
  pd "oa-none-empty"
    (A.describe_openai ~format:None ~native_format:(Some ""));
  pd "oa-empty-none"
    (A.describe_openai ~format:(Some "") ~native_format:None);
  pd "oa-PCM" (A.describe_openai ~format:(Some "PCM") ~native_format:None);
  pd "oa-unknown"
    (A.describe_openai ~format:(Some "ogg") ~native_format:None);
  (* describe_deepgram: encoding x container *)
  let encs =
    [ None; Some "linear16"; Some "mulaw"; Some "alaw"; Some "mp3";
      Some "wav"; Some ""; Some "LINEAR16"; Some "opus" ]
  in
  let conts = [ None; Some "none"; Some "wav"; Some "WAV"; Some ""; Some "ogg" ] in
  List.iteri
    (fun ei encoding ->
      List.iteri
        (fun ci container ->
          pd
            (Printf.sprintf "dg-e%d-c%d" ei ci)
            (A.describe_deepgram ~encoding ~container ~sample_rate:None))
        conts)
    encs;
  pd "dg-rate0"
    (A.describe_deepgram ~encoding:(Some "linear16")
       ~container:(Some "none") ~sample_rate:(Some 0));
  pd "dg-rate-neg"
    (A.describe_deepgram ~encoding:(Some "mulaw") ~container:(Some "none")
       ~sample_rate:(Some (-5)));
  pd "dg-rate-ignored-wav"
    (A.describe_deepgram ~encoding:(Some "linear16")
       ~container:(Some "wav") ~sample_rate:(Some 12345));
  pd "dg-rate-ignored-mp3"
    (A.describe_deepgram ~encoding:(Some "mp3") ~container:None
       ~sample_rate:(Some 12345));
  (* sample_rate_of_mime *)
  List.iteri
    (fun i m -> pio (Printf.sprintf "srm%02d" i) (A.sample_rate_of_mime m))
    [ None; Some ""; Some "audio/L16;codec=pcm;rate=24000";
      Some "audio/L16;rate=8000"; Some "RATE=16000"; Some "Rate=11025";
      Some "xrate=123"; Some "rate="; Some "rate=;rate=16000";
      Some "rate=abc;rate=16000"; Some "rate=-5"; Some "rate= 5";
      Some "rate=+5"; Some "rate=0016000x"; Some "rate=16000.5";
      Some "rate=0"; Some "rate=4611686018427387903";
      Some "rate=4611686018427387904"; Some "rate=99999999999999999999999";
      Some "rate=00000000000000000000000001"; Some "rat=5"; Some "rate";
      Some "rate=5rate=6"; Some "audio/wav; rate =8000";
      Some "\xffrate=42" ];
  (* describe_google *)
  List.iteri
    (fun i m -> pd (Printf.sprintf "gg%02d" i) (A.describe_google ~mime_type:m))
    [ None; Some ""; Some "audio/wav"; Some "AUDIO/WAV";
      Some " audio/wav ; rate=8000"; Some "audio/wav;rate=0";
      Some "audio/wav;rate="; Some "audio/wav;rate=99999999999999999";
      Some "audio/L16;codec=pcm;rate=16000"; Some "Audio/PCM";
      Some " audio/mpeg "; Some "\x0baudio/wav\x0b";
      Some "\x0caudio/wav\x0c"; Some "audio/wavx"; Some ";rate=4000";
      Some "audio/wav;RATE=22050"; Some "text/plain;rate=1;rate=2";
      Some "\xff\xfe" ];
  (* provider_of_route *)
  List.iter
    (fun r -> p ("prov-" ^ r) (A.provider_of_route r))
    [ "openai-speech"; "google-speech"; "elevenlabs-speech";
      "cartesia-speech"; "deepgram-speech"; "xai-speech"; ""; "openai";
      "OpenAI-speech"; "custom-route" ];
  (* is_gemini_38_tts / is_gemini_38 *)
  List.iteri
    (fun i m ->
      pb (Printf.sprintf "gem%02d" i) (A.is_gemini_38_tts m);
      pb (Printf.sprintf "gem38-%02d" i) (A.is_gemini_38 m))
    [ ""; "gemini-3.8-"; "gemini-3.8-tts"; "gemini-3.8--tts";
      "gemini-3.8-x-tts"; "gemini-3.8-x-tts-hd"; "gemini-3.8-x-ttsfoo";
      "gemini-3.8-x-ttsfoo-tts"; "gemini-3.8-x-tt"; "gemini-3.8-x-tt-tts";
      "gemini-3.8-tts-tts"; "gemini-3.80-x-tts"; "gemini-3.8";
      "GEMINI-3.8-x-tts"; "gemini-3.8-X-TTS"; "xgemini-3.8-x-tts";
      "gemini-3.8--tts-"; "gemini-3.8-a-b-c-tts"; "gemini-3.8-\xff-tts" ];
  (* check_unsupported_full: order + presence semantics *)
  let full ?speed ?language ?provider ?language_allowed ~route ~model
      ~format ~timestamps ~instructions ~voice ~stream () =
    A.check_unsupported_full ?speed ?language ?provider ?language_allowed
      ~route ~model ~format ~timestamps ~instructions ~voice ~stream ()
  in
  let base route =
    full ~route ~model:"m" ~format:None ~timestamps:false
      ~instructions:None ~voice:None ~stream:false ()
  in
  List.iter
    (fun r -> pu ("cu-base-" ^ r) (base r))
    [ "openai-speech"; "google-speech"; "elevenlabs-speech";
      "cartesia-speech"; "deepgram-speech"; "xai-speech"; "unknown"; "" ];
  (* openai order: language > timestamps > format *)
  pu "cu-oa-lang"
    (full ~language:(Some "en") ~route:"openai-speech" ~model:"m"
       ~format:(Some "ogg") ~timestamps:true ~instructions:(Some "i")
       ~voice:(Some "v") ~stream:true ());
  pu "cu-oa-lang-allowed"
    (full ~language:(Some "en") ~language_allowed:true
       ~route:"openai-speech" ~model:"m" ~format:(Some "ogg")
       ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  pu "cu-oa-lang-explicit-none"
    (full ~language:None ~route:"openai-speech" ~model:"m"
       ~format:None ~timestamps:false ~instructions:None ~voice:None
       ~stream:false ());
  pu "cu-oa-lang-empty"
    (full ~language:(Some (Some "")) ~route:"openai-speech" ~model:"m"
       ~format:None ~timestamps:false ~instructions:None ~voice:None
       ~stream:false ());
  List.iter
    (fun f ->
      pu ("cu-oa-fmt-" ^ f)
        (full ~route:"openai-speech" ~model:"m" ~format:(Some f)
           ~timestamps:false ~instructions:None ~voice:None ~stream:false ()))
    [ "mp3"; "opus"; "aac"; "flac"; "wav"; "pcm"; "MP3"; ""; "ogg" ];
  (* google order: instructions > speed > timestamps > pcm-gemini > format *)
  pu "cu-gg-all"
    (full ~speed:(Some 1.5) ~route:"google-speech"
       ~model:"gemini-3.8-x-tts" ~format:(Some "pcm") ~timestamps:true
       ~instructions:(Some "i") ~voice:None ~stream:false ());
  pu "cu-gg-speed-nan"
    (full ~speed:(Some nan) ~route:"google-speech" ~model:"m"
       ~format:None ~timestamps:true ~instructions:None ~voice:None
       ~stream:false ());
  pu "cu-gg-speed-explicit-none"
    (full ~speed:None ~route:"google-speech" ~model:"m"
       ~format:None ~timestamps:false ~instructions:None ~voice:None
       ~stream:false ());
  pu "cu-gg-ts"
    (full ~route:"google-speech" ~model:"gemini-3.8-x-tts"
       ~format:(Some "pcm") ~timestamps:true ~instructions:None
       ~voice:None ~stream:false ());
  pu "cu-gg-pcm-gem-nostream"
    (full ~route:"google-speech" ~model:"gemini-3.8-x-tts"
       ~format:(Some "pcm") ~timestamps:false ~instructions:None
       ~voice:None ~stream:false ());
  pu "cu-gg-pcm-gem-stream"
    (full ~route:"google-speech" ~model:"gemini-3.8-x-tts"
       ~format:(Some "pcm") ~timestamps:false ~instructions:None
       ~voice:None ~stream:true ());
  pu "cu-gg-pcm-other"
    (full ~route:"google-speech" ~model:"other" ~format:(Some "pcm")
       ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  pu "cu-gg-wav"
    (full ~route:"google-speech" ~model:"m" ~format:(Some "wav")
       ~timestamps:false ~instructions:None ~voice:None ~stream:true ());
  (* elevenlabs *)
  pu "cu-el-instr"
    (full ~route:"elevenlabs-speech" ~model:"m" ~format:(Some "wav")
       ~timestamps:true ~instructions:(Some "") ~voice:None ~stream:true ());
  pu "cu-el-stream-wav"
    (full ~route:"elevenlabs-speech" ~model:"m" ~format:(Some "wav")
       ~timestamps:false ~instructions:None ~voice:None ~stream:true ());
  pu "cu-el-nostream-wav"
    (full ~route:"elevenlabs-speech" ~model:"m" ~format:(Some "wav")
       ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  pu "cu-el-stream-mp3"
    (full ~route:"elevenlabs-speech" ~model:"m" ~format:(Some "mp3")
       ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  (* cartesia *)
  List.iter
    (fun (tag, format, timestamps, stream) ->
      pu ("cu-ca-" ^ tag)
        (full ~route:"cartesia-speech" ~model:"m" ~format ~timestamps
           ~instructions:None ~voice:None ~stream ()))
    [ ("pcm-stream", Some "pcm", false, true);
      ("wav-stream", Some "wav", false, true);
      ("mp3-ts", Some "mp3", true, false);
      ("wav-plain", Some "wav", false, false);
      ("none-stream", None, false, true);
      ("ogg-plain", Some "ogg", false, false);
      ("ogg-stream", Some "ogg", false, true);
      ("empty", Some "", false, false) ];
  pu "cu-ca-instr-first"
    (full ~route:"cartesia-speech" ~model:"m" ~format:(Some "ogg")
       ~timestamps:true ~instructions:(Some "i") ~voice:None ~stream:true ());
  (* deepgram order: voice > language > instructions > timestamps *)
  pu "cu-dg-all"
    (full ~language:(Some "en") ~route:"deepgram-speech" ~model:"m"
       ~format:(Some "ogg") ~timestamps:true ~instructions:(Some "i")
       ~voice:(Some "v") ~stream:true ());
  pu "cu-dg-lang"
    (full ~language:(Some "en") ~route:"deepgram-speech" ~model:"m"
       ~format:None ~timestamps:true ~instructions:(Some "i") ~voice:None
       ~stream:false ());
  pu "cu-dg-instr"
    (full ~route:"deepgram-speech" ~model:"m" ~format:None
       ~timestamps:true ~instructions:(Some "i") ~voice:None ~stream:false ());
  pu "cu-dg-ts"
    (full ~route:"deepgram-speech" ~model:"m" ~format:(Some "ogg")
       ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  (* xai *)
  List.iter
    (fun f ->
      pu ("cu-xai-fmt-" ^ f)
        (full ~route:"xai-speech" ~model:"m" ~format:(Some f)
           ~timestamps:true ~instructions:None ~voice:None ~stream:true ()))
    [ "mp3"; "wav"; "pcm"; "mulaw"; "alaw"; "opus"; "" ];
  pu "cu-xai-instr-first"
    (full ~route:"xai-speech" ~model:"m" ~format:(Some "opus")
       ~timestamps:false ~instructions:(Some "i") ~voice:None ~stream:false ());
  (* provider override, incl. empty; unknown route never *)
  pu "cu-provider-override"
    (full ~provider:"custom" ~route:"openai-speech" ~model:"m"
       ~format:None ~timestamps:true ~instructions:None ~voice:None
       ~stream:false ());
  pu "cu-provider-empty"
    (full ~provider:"" ~route:"openai-speech" ~model:"m" ~format:None
       ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  pu "cu-unknown-all"
    (full ~speed:(Some 1.) ~language:(Some "en")
       ~route:"mystery" ~model:"gemini-3.8-x-tts" ~format:(Some "ogg")
       ~timestamps:true ~instructions:(Some "i") ~voice:(Some "v")
       ~stream:true ());
  (* check_unsupported wrapper: no speed/language/provider *)
  pu "cu-wrap-google-pcm-gem"
    (A.check_unsupported ~route:"google-speech" ~model:"gemini-3.8-x-tts"
       ~format:(Some "pcm") ~timestamps:false ~instructions:None
       ~voice:None ~stream:false);
  pu "cu-wrap-openai-ts"
    (A.check_unsupported ~route:"openai-speech" ~model:"m" ~format:None
       ~timestamps:true ~instructions:None ~voice:None ~stream:false);
  pu "cu-wrap-deepgram-ts"
    (A.check_unsupported ~route:"deepgram-speech" ~model:"m" ~format:None
       ~timestamps:true ~instructions:None ~voice:None ~stream:false);
  (* valid_speed *)
  List.iteri
    (fun i s -> pb (Printf.sprintf "vs%02d" i) (A.valid_speed s))
    [ None; Some 1.; Some 0.; Some (-0.); Some (-1.); Some nan;
      Some infinity; Some neg_infinity; Some 1e-320; Some 4.9e-324 ];
  (* parse_usage_header *)
  List.iteri
    (fun i v -> pfo (Printf.sprintf "puh%02d" i) (A.parse_usage_header v))
    [ None; Some ""; Some " "; Some "\t\n\r\x0c"; Some "5"; Some " 5 ";
      Some "+5"; Some "-5"; Some "-0"; Some "0"; Some ".5"; Some "5.";
      Some "1e3"; Some "1E-3"; Some "0x1p4"; Some "0x10"; Some "1_000";
      Some "_1"; Some "1_"; Some "inf"; Some "Infinity"; Some "-inf";
      Some "nan"; Some "nan(123)"; Some "5 5"; Some "5x"; Some "x5";
      Some "\x0b5"; Some "\x0b 5"; Some "5\x0b"; Some "1e999";
      Some "1e-999"; Some "-1e-999"; Some "0.1"; Some "  +0x1.8p1  ";
      Some "5\n5"; Some "."; Some "+"; Some "e5"; Some "1e"; Some "1e+" ];
  (* classify_openai_frame *)
  List.iteri
    (fun i f -> pe (Printf.sprintf "cof%02d" i) (A.classify_openai_frame f))
    [ ""; "not json"; "{"; "null"; "[]"; "123"; "\"x\""; "{}";
      "{\"type\":\"speech.audio.delta\",\"audio\":\"aGVsbG8=\"}";
      "{\"type\":\"speech.audio.delta\",\"audio\":\"\"}";
      "{\"type\":\"speech.audio.delta\",\"audio\":\"===\"}";
      "{\"type\":\"speech.audio.delta\",\"audio\":\"a-b_c\"}";
      "{\"type\":\"speech.audio.delta\",\"audio\":\"a b\"}";
      "{\"type\":\"speech.audio.delta\",\"audio\":\"a\\nb\"}";
      "{\"type\":\"speech.audio.delta\"}";
      "{\"type\":\"speech.audio.delta\",\"audio\":123}";
      "{\"type\":\"speech.audio.delta\",\"audio\":null}";
      "{\"type\":\"speech.audio.done\"}";
      "{\"type\":123,\"audio\":\"!!!\"}";
      "{\"audio\":\"!!!\"}";
      "{\"type\":\"speech.audio.delta\",\"type\":\"other\",\"audio\":\"!!!\"}";
      "{\"type\":\"other\",\"type\":\"speech.audio.delta\",\"audio\":\"!!!\"}";
      "{/*c*/\"type\":\"speech.audio.delta\",\"audio\":\"QUJD\",}";
      "\xef\xbb\xbf{\"type\":\"speech.audio.delta\",\"audio\":\"QUJD\"}";
      "{\"type\":\"speech.audio.delta\",\"audio\":\"\xc3\xa9\"}" ];
  (* classify_cartesia_frame *)
  List.iteri
    (fun i f -> pe (Printf.sprintf "ccf%02d" i) (A.classify_cartesia_frame f))
    [ ""; "not json"; "null"; "[]"; "{}";
      "{\"type\":\"error\",\"title\":\"T\",\"message\":\"M\"}";
      "{\"type\":\"error\"}";
      "{\"type\":\"error\",\"title\":1,\"message\":null}";
      "{\"type\":\"error\",\"title\":\"\",\"message\":\"\"}";
      "{\"type\":\"Error\",\"title\":\"T\"}";
      "{\"type\":\"data\",\"title\":\"T\"}";
      "{\"type\":\"error\",\"title\":\"a\",\"title\":\"b\",\"message\":\"m\"}";
      "{\"type\":\"error\",\"message\":\"\xff\"}" ];
  (* classify_google_body *)
  List.iteri
    (fun i f -> pe (Printf.sprintf "cgb%02d" i) (A.classify_google_body f))
    [ ""; "not json"; "null"; "{}";
      "{\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}";
      "{\"promptFeedback\":{\"blockReason\":null}}";
      "{\"promptFeedback\":{\"blockReason\":0}}";
      "{\"promptFeedback\":{}}";
      "{\"promptFeedback\":\"blockReason\"}";
      "{\"promptFeedback\":[{\"blockReason\":1}]}";
      "{\"promptFeedback\":null}";
      "{\"candidates\":[]}";
      "{\"promptFeedback\":{\"blockReason\":\"X\"},\"promptFeedback\":{}}" ];
  (* parse_record *)
  List.iteri
    (fun i l -> pr (Printf.sprintf "prec%02d" i) (A.parse_record l))
    [ ""; "not json"; "null"; "[]"; "123"; "\"x\""; "{}";
      "{\"audio_base64\":\"QUJD\"}";
      "{\"audio_base64\":123}";
      "{\"audio_base64\":\"QQ==\",\"alignment\":{\"characters\":[\"a\",\"b\"],\"character_start_times_seconds\":[0,0.5],\"character_end_times_seconds\":[0.5,1]}}";
      "{\"alignment\":{\"characters\":[\"a\",1,\"b\",null,\"c\"],\"character_start_times_seconds\":[0,\"x\",2],\"character_end_times_seconds\":[1]}}";
      "{\"alignment\":{\"characters\":[\"a\"],\"character_start_times_seconds\":[1e999,-0],\"character_end_times_seconds\":[-0.0]}}";
      "{\"alignment\":\"nope\"}";
      "{\"alignment\":null}";
      "{\"alignment\":{\"characters\":\"ab\"}}";
      "{\"alignment\":{\"characters\":[],\"character_start_times_seconds\":[1]}}";
      "{\"audio_base64\":\"a\",\"audio_base64\":\"b\"}";
      "{\"alignment\":{\"characters\":[\"\\u00e9\",\"\\ud83d\\ude00\"]}}" ];
  (* records_of_chunks + event_types_of_records *)
  let show_chunks tag chunks =
    let records = A.records_of_chunks chunks in
    pi tag (List.length records);
    List.iteri (fun i r -> pr (Printf.sprintf "%s-r%d" tag i) (Some r)) records;
    p (tag ^ "-events")
      (String.concat "," (A.event_types_of_records records))
  in
  show_chunks "ch-empty" [];
  show_chunks "ch-one" [ "{\"audio_base64\":\"QQ==\"}\n" ];
  show_chunks "ch-no-newline" [ "{\"audio_base64\":\"QQ==\"}" ];
  show_chunks "ch-split" [ "{\"audio_base64\":"; "\"QQ==\"}\n{\"audio_";
                           "base64\":\"Qg==\"}\n" ];
  show_chunks "ch-multi" [ "{\"audio_base64\":\"QQ==\"}\n{\"audio_base64\":\"Qg==\"}\n" ];
  show_chunks "ch-blank-lines" [ "\n  \n\t\n{\"audio_base64\":\"QQ==\"}\n\n" ];
  show_chunks "ch-crlf" [ "{\"audio_base64\":\"QQ==\"}\r\n" ];
  show_chunks "ch-spaces" [ "  {\"audio_base64\":\"QQ==\"}  \n" ];
  show_chunks "ch-vt" [ "\x0b{\"audio_base64\":\"QQ==\"}\n" ];
  show_chunks "ch-bad-then-good"
    [ "not json\n{\"audio_base64\":\"QQ==\"}\n{\"bad\"\n{\"audio_base64\":\"Qg==\"}\n" ];
  show_chunks "ch-nonobject" [ "null\n123\n" ];
  show_chunks "ch-trailing-partial"
    [ "{\"audio_base64\":\"QQ==\"}\n{\"audio_base64\":\"Qg==\"}" ];
  show_chunks "ch-empty-chunks" [ ""; ""; "{\"audio_base64\":\"QQ==\"}\n"; "" ];
  p "events-empty" (String.concat "," (A.event_types_of_records []))
