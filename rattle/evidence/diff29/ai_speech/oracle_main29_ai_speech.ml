(* Slice 29 differential driver (oracle side): ai_speech
   (399 lines, dep Json only). Scenario-for-scenario mirror
   of slice29_ai_speech_rattle.inc (probe scenarios from
   probe_ai_speech.ml plus x01-x10 counterexamples).
   Prints hex so non-UTF8 bytes are exact; floats print as
   Int64 bits. Compile beside verbatim copies of cat-sla
   lib/json.ml and lib/ai_speech.ml:
   ocamlc -w -a -thread -I +unix -o oracle29_ai_speech
     unix.cma threads.cma json.ml ai_speech.ml
     oracle_main29_ai_speech.ml
   where oracle_main29_ai_speech.ml is this file plus
   let () = slice29_ai_speech_run (). *)
module A = Ai_speech

let s29_hex s =
  let b = Buffer.create 16 in
  String.iter (fun c -> Printf.bprintf b "%02x" (Char.code c)) s;
  Buffer.contents b

let s29_p l s = Printf.printf "%s %s\n" l (s29_hex s)
let s29_pi l i = Printf.printf "%s %d\n" l i
let s29_pb l b = Printf.printf "%s %b\n" l b
let s29_pf l f = s29_p l (Int64.to_string (Int64.bits_of_float f))
let s29_pfo l = function None -> s29_p l "<none>" | Some f -> s29_pf l f
let s29_pio l = function
  | None -> s29_p l "<none>"
  | Some i -> s29_p l (string_of_int i)

let s29_opt_s = function None -> "<none>" | Some s -> s
let s29_opt_i = function None -> "<none>" | Some i -> string_of_int i

let s29_pd l (d : A.described) =
  let info =
    match d.info with
    | None -> "<none>"
    | Some i ->
        String.concat "|"
          [ i.format; s29_opt_s i.encoding; s29_opt_i i.sample_rate;
            s29_opt_i i.channels ]
  in
  s29_p l (d.media_type ^ " :: " ^ info)

let s29_pu l = function
  | None -> s29_p l "<none>"
  | Some (u : A.unsupported) ->
      s29_p l (String.concat "|" [ u.operation; u.provider; u.route ])

let s29_pe l = function
  | None -> s29_p l "<none>"
  | Some A.Provider_incomplete -> s29_p l "Provider_incomplete"
  | Some (A.Invalid_output s) -> s29_p l ("Invalid_output:" ^ s)
  | Some (A.Invalid_request s) -> s29_p l ("Invalid_request:" ^ s)
  | Some (A.Content_filter s) -> s29_p l ("Content_filter:" ^ s)

let s29_pr l = function
  | None -> s29_p l "<none>"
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
      s29_p l (r.audio_base64 ^ " :: " ^ String.concat ";" items)

(* Optional arguments forward transparently: the caller
   passes the request's own option value. *)
let s29_full ?speed ?language ?provider ?language_allowed ~route ~model
    ~format ~timestamps ~instructions ~voice ~stream () =
  A.check_unsupported_full ?speed ?language ?provider ?language_allowed
    ~route ~model ~format ~timestamps ~instructions ~voice ~stream ()

let s29_show_chunks tag chunks =
  let records = A.records_of_chunks chunks in
  s29_pi tag (List.length records);
  List.iteri
    (fun i r -> s29_pr (Printf.sprintf "%s-r%d" tag i) (Some r))
    records;
  s29_p (tag ^ "-events")
    (String.concat "," (A.event_types_of_records records))

let slice29_ai_speech_run () =

  s29_p "mime-wav" (A.mime_of_format "wav");
  s29_p "mime-pcm" (A.mime_of_format "pcm");
  s29_p "mime-opus" (A.mime_of_format "opus");
  s29_p "mime-aac" (A.mime_of_format "aac");
  s29_p "mime-flac" (A.mime_of_format "flac");
  s29_p "mime-mp3" (A.mime_of_format "mp3");
  s29_p "mime-" (A.mime_of_format "");
  s29_p "mime-WAV" (A.mime_of_format "WAV");
  s29_p "mime-Mp3" (A.mime_of_format "Mp3");
  s29_p "mime-ogg" (A.mime_of_format "ogg");
  s29_p "mime-mulaw" (A.mime_of_format "mulaw");
  s29_p "mime- wav" (A.mime_of_format " wav");
  s29_p "mime-wav " (A.mime_of_format "wav ");
  s29_pd "oa-none-none" (A.describe_openai ~format:None ~native_format:None);
  s29_pd "oa-wav-none" (A.describe_openai ~format:(Some "wav") ~native_format:None);
  s29_pd "oa-pcm-none" (A.describe_openai ~format:(Some "pcm") ~native_format:None);
  s29_pd "oa-wav-pcm" (A.describe_openai ~format:(Some "wav") ~native_format:(Some "pcm"));
  s29_pd "oa-pcm-wav" (A.describe_openai ~format:(Some "pcm") ~native_format:(Some "wav"));
  s29_pd "oa-none-empty" (A.describe_openai ~format:None ~native_format:(Some ""));
  s29_pd "oa-empty-none" (A.describe_openai ~format:(Some "") ~native_format:None);
  s29_pd "oa-PCM" (A.describe_openai ~format:(Some "PCM") ~native_format:None);
  s29_pd "oa-unknown" (A.describe_openai ~format:(Some "ogg") ~native_format:None);
  s29_pd "dg-e0-c0" (A.describe_deepgram ~encoding:None ~container:None ~sample_rate:None);
  s29_pd "dg-e0-c1" (A.describe_deepgram ~encoding:None ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e0-c2" (A.describe_deepgram ~encoding:None ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e0-c3" (A.describe_deepgram ~encoding:None ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e0-c4" (A.describe_deepgram ~encoding:None ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e0-c5" (A.describe_deepgram ~encoding:None ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-e1-c0" (A.describe_deepgram ~encoding:(Some "linear16") ~container:None ~sample_rate:None);
  s29_pd "dg-e1-c1" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e1-c2" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e1-c3" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e1-c4" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e1-c5" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-e2-c0" (A.describe_deepgram ~encoding:(Some "mulaw") ~container:None ~sample_rate:None);
  s29_pd "dg-e2-c1" (A.describe_deepgram ~encoding:(Some "mulaw") ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e2-c2" (A.describe_deepgram ~encoding:(Some "mulaw") ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e2-c3" (A.describe_deepgram ~encoding:(Some "mulaw") ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e2-c4" (A.describe_deepgram ~encoding:(Some "mulaw") ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e2-c5" (A.describe_deepgram ~encoding:(Some "mulaw") ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-e3-c0" (A.describe_deepgram ~encoding:(Some "alaw") ~container:None ~sample_rate:None);
  s29_pd "dg-e3-c1" (A.describe_deepgram ~encoding:(Some "alaw") ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e3-c2" (A.describe_deepgram ~encoding:(Some "alaw") ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e3-c3" (A.describe_deepgram ~encoding:(Some "alaw") ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e3-c4" (A.describe_deepgram ~encoding:(Some "alaw") ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e3-c5" (A.describe_deepgram ~encoding:(Some "alaw") ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-e4-c0" (A.describe_deepgram ~encoding:(Some "mp3") ~container:None ~sample_rate:None);
  s29_pd "dg-e4-c1" (A.describe_deepgram ~encoding:(Some "mp3") ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e4-c2" (A.describe_deepgram ~encoding:(Some "mp3") ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e4-c3" (A.describe_deepgram ~encoding:(Some "mp3") ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e4-c4" (A.describe_deepgram ~encoding:(Some "mp3") ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e4-c5" (A.describe_deepgram ~encoding:(Some "mp3") ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-e5-c0" (A.describe_deepgram ~encoding:(Some "wav") ~container:None ~sample_rate:None);
  s29_pd "dg-e5-c1" (A.describe_deepgram ~encoding:(Some "wav") ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e5-c2" (A.describe_deepgram ~encoding:(Some "wav") ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e5-c3" (A.describe_deepgram ~encoding:(Some "wav") ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e5-c4" (A.describe_deepgram ~encoding:(Some "wav") ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e5-c5" (A.describe_deepgram ~encoding:(Some "wav") ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-e6-c0" (A.describe_deepgram ~encoding:(Some "") ~container:None ~sample_rate:None);
  s29_pd "dg-e6-c1" (A.describe_deepgram ~encoding:(Some "") ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e6-c2" (A.describe_deepgram ~encoding:(Some "") ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e6-c3" (A.describe_deepgram ~encoding:(Some "") ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e6-c4" (A.describe_deepgram ~encoding:(Some "") ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e6-c5" (A.describe_deepgram ~encoding:(Some "") ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-e7-c0" (A.describe_deepgram ~encoding:(Some "LINEAR16") ~container:None ~sample_rate:None);
  s29_pd "dg-e7-c1" (A.describe_deepgram ~encoding:(Some "LINEAR16") ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e7-c2" (A.describe_deepgram ~encoding:(Some "LINEAR16") ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e7-c3" (A.describe_deepgram ~encoding:(Some "LINEAR16") ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e7-c4" (A.describe_deepgram ~encoding:(Some "LINEAR16") ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e7-c5" (A.describe_deepgram ~encoding:(Some "LINEAR16") ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-e8-c0" (A.describe_deepgram ~encoding:(Some "opus") ~container:None ~sample_rate:None);
  s29_pd "dg-e8-c1" (A.describe_deepgram ~encoding:(Some "opus") ~container:(Some "none") ~sample_rate:None);
  s29_pd "dg-e8-c2" (A.describe_deepgram ~encoding:(Some "opus") ~container:(Some "wav") ~sample_rate:None);
  s29_pd "dg-e8-c3" (A.describe_deepgram ~encoding:(Some "opus") ~container:(Some "WAV") ~sample_rate:None);
  s29_pd "dg-e8-c4" (A.describe_deepgram ~encoding:(Some "opus") ~container:(Some "") ~sample_rate:None);
  s29_pd "dg-e8-c5" (A.describe_deepgram ~encoding:(Some "opus") ~container:(Some "ogg") ~sample_rate:None);
  s29_pd "dg-rate0" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "none") ~sample_rate:(Some (0)));
  s29_pd "dg-rate-neg" (A.describe_deepgram ~encoding:(Some "mulaw") ~container:(Some "none") ~sample_rate:(Some (-5)));
  s29_pd "dg-rate-ignored-wav" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "wav") ~sample_rate:(Some (12345)));
  s29_pd "dg-rate-ignored-mp3" (A.describe_deepgram ~encoding:(Some "mp3") ~container:None ~sample_rate:(Some (12345)));
  s29_pd "x01-dg-container-none-space" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "none ") ~sample_rate:None);
  s29_pd "x02-dg-container-None" (A.describe_deepgram ~encoding:(Some "linear16") ~container:(Some "None") ~sample_rate:None);
  s29_pio "srm00" (A.sample_rate_of_mime None);
  s29_pio "srm01" (A.sample_rate_of_mime (Some ""));
  s29_pio "srm02" (A.sample_rate_of_mime (Some "audio/L16;codec=pcm;rate=24000"));
  s29_pio "srm03" (A.sample_rate_of_mime (Some "audio/L16;rate=8000"));
  s29_pio "srm04" (A.sample_rate_of_mime (Some "RATE=16000"));
  s29_pio "srm05" (A.sample_rate_of_mime (Some "Rate=11025"));
  s29_pio "srm06" (A.sample_rate_of_mime (Some "xrate=123"));
  s29_pio "srm07" (A.sample_rate_of_mime (Some "rate="));
  s29_pio "srm08" (A.sample_rate_of_mime (Some "rate=;rate=16000"));
  s29_pio "srm09" (A.sample_rate_of_mime (Some "rate=abc;rate=16000"));
  s29_pio "srm10" (A.sample_rate_of_mime (Some "rate=-5"));
  s29_pio "srm11" (A.sample_rate_of_mime (Some "rate= 5"));
  s29_pio "srm12" (A.sample_rate_of_mime (Some "rate=+5"));
  s29_pio "srm13" (A.sample_rate_of_mime (Some "rate=0016000x"));
  s29_pio "srm14" (A.sample_rate_of_mime (Some "rate=16000.5"));
  s29_pio "srm15" (A.sample_rate_of_mime (Some "rate=0"));
  s29_pio "srm16" (A.sample_rate_of_mime (Some "rate=4611686018427387903"));
  s29_pio "srm17" (A.sample_rate_of_mime (Some "rate=4611686018427387904"));
  s29_pio "srm18" (A.sample_rate_of_mime (Some "rate=99999999999999999999999"));
  s29_pio "srm19" (A.sample_rate_of_mime (Some "rate=00000000000000000000000001"));
  s29_pio "srm20" (A.sample_rate_of_mime (Some "rat=5"));
  s29_pio "srm21" (A.sample_rate_of_mime (Some "rate"));
  s29_pio "srm22" (A.sample_rate_of_mime (Some "rate=5rate=6"));
  s29_pio "srm23" (A.sample_rate_of_mime (Some "audio/wav; rate =8000"));
  s29_pio "srm24" (A.sample_rate_of_mime (Some "\xffrate=42"));
  s29_pio "srm25" (A.sample_rate_of_mime (Some "rate=5;rate="));
  s29_pio "srm26" (A.sample_rate_of_mime (Some "rate==5"));
  s29_pio "srm27" (A.sample_rate_of_mime (Some "raterate=7"));
  s29_pd "gg00" (A.describe_google ~mime_type:None);
  s29_pd "gg01" (A.describe_google ~mime_type:(Some ""));
  s29_pd "gg02" (A.describe_google ~mime_type:(Some "audio/wav"));
  s29_pd "gg03" (A.describe_google ~mime_type:(Some "AUDIO/WAV"));
  s29_pd "gg04" (A.describe_google ~mime_type:(Some " audio/wav ; rate=8000"));
  s29_pd "gg05" (A.describe_google ~mime_type:(Some "audio/wav;rate=0"));
  s29_pd "gg06" (A.describe_google ~mime_type:(Some "audio/wav;rate="));
  s29_pd "gg07" (A.describe_google ~mime_type:(Some "audio/wav;rate=99999999999999999"));
  s29_pd "gg08" (A.describe_google ~mime_type:(Some "audio/L16;codec=pcm;rate=16000"));
  s29_pd "gg09" (A.describe_google ~mime_type:(Some "Audio/PCM"));
  s29_pd "gg10" (A.describe_google ~mime_type:(Some " audio/mpeg "));
  s29_pd "gg11" (A.describe_google ~mime_type:(Some "\x0baudio/wav\x0b"));
  s29_pd "gg12" (A.describe_google ~mime_type:(Some "\x0caudio/wav\x0c"));
  s29_pd "gg13" (A.describe_google ~mime_type:(Some "audio/wavx"));
  s29_pd "gg14" (A.describe_google ~mime_type:(Some ";rate=4000"));
  s29_pd "gg15" (A.describe_google ~mime_type:(Some "audio/wav;RATE=22050"));
  s29_pd "gg16" (A.describe_google ~mime_type:(Some "text/plain;rate=1;rate=2"));
  s29_pd "gg17" (A.describe_google ~mime_type:(Some "\xff\xfe"));
  s29_pd "gg18" (A.describe_google ~mime_type:(Some "audio/wav;"));
  s29_pd "gg19" (A.describe_google ~mime_type:(Some "audio/wav ;x"));
  s29_pd "gg20" (A.describe_google ~mime_type:(Some ";audio/wav"));
  s29_p "prov-openai-speech" (A.provider_of_route "openai-speech");
  s29_p "prov-google-speech" (A.provider_of_route "google-speech");
  s29_p "prov-elevenlabs-speech" (A.provider_of_route "elevenlabs-speech");
  s29_p "prov-cartesia-speech" (A.provider_of_route "cartesia-speech");
  s29_p "prov-deepgram-speech" (A.provider_of_route "deepgram-speech");
  s29_p "prov-xai-speech" (A.provider_of_route "xai-speech");
  s29_p "prov-" (A.provider_of_route "");
  s29_p "prov-openai" (A.provider_of_route "openai");
  s29_p "prov-OpenAI-speech" (A.provider_of_route "OpenAI-speech");
  s29_p "prov-custom-route" (A.provider_of_route "custom-route");
  s29_pb "gem00" (A.is_gemini_38_tts "");
  s29_pb "gem38-00" (A.is_gemini_38 "");
  s29_pb "gem01" (A.is_gemini_38_tts "gemini-3.8-");
  s29_pb "gem38-01" (A.is_gemini_38 "gemini-3.8-");
  s29_pb "gem02" (A.is_gemini_38_tts "gemini-3.8-tts");
  s29_pb "gem38-02" (A.is_gemini_38 "gemini-3.8-tts");
  s29_pb "gem03" (A.is_gemini_38_tts "gemini-3.8--tts");
  s29_pb "gem38-03" (A.is_gemini_38 "gemini-3.8--tts");
  s29_pb "gem04" (A.is_gemini_38_tts "gemini-3.8-x-tts");
  s29_pb "gem38-04" (A.is_gemini_38 "gemini-3.8-x-tts");
  s29_pb "gem05" (A.is_gemini_38_tts "gemini-3.8-x-tts-hd");
  s29_pb "gem38-05" (A.is_gemini_38 "gemini-3.8-x-tts-hd");
  s29_pb "gem06" (A.is_gemini_38_tts "gemini-3.8-x-ttsfoo");
  s29_pb "gem38-06" (A.is_gemini_38 "gemini-3.8-x-ttsfoo");
  s29_pb "gem07" (A.is_gemini_38_tts "gemini-3.8-x-ttsfoo-tts");
  s29_pb "gem38-07" (A.is_gemini_38 "gemini-3.8-x-ttsfoo-tts");
  s29_pb "gem08" (A.is_gemini_38_tts "gemini-3.8-x-tt");
  s29_pb "gem38-08" (A.is_gemini_38 "gemini-3.8-x-tt");
  s29_pb "gem09" (A.is_gemini_38_tts "gemini-3.8-x-tt-tts");
  s29_pb "gem38-09" (A.is_gemini_38 "gemini-3.8-x-tt-tts");
  s29_pb "gem10" (A.is_gemini_38_tts "gemini-3.8-tts-tts");
  s29_pb "gem38-10" (A.is_gemini_38 "gemini-3.8-tts-tts");
  s29_pb "gem11" (A.is_gemini_38_tts "gemini-3.80-x-tts");
  s29_pb "gem38-11" (A.is_gemini_38 "gemini-3.80-x-tts");
  s29_pb "gem12" (A.is_gemini_38_tts "gemini-3.8");
  s29_pb "gem38-12" (A.is_gemini_38 "gemini-3.8");
  s29_pb "gem13" (A.is_gemini_38_tts "GEMINI-3.8-x-tts");
  s29_pb "gem38-13" (A.is_gemini_38 "GEMINI-3.8-x-tts");
  s29_pb "gem14" (A.is_gemini_38_tts "gemini-3.8-X-TTS");
  s29_pb "gem38-14" (A.is_gemini_38 "gemini-3.8-X-TTS");
  s29_pb "gem15" (A.is_gemini_38_tts "xgemini-3.8-x-tts");
  s29_pb "gem38-15" (A.is_gemini_38 "xgemini-3.8-x-tts");
  s29_pb "gem16" (A.is_gemini_38_tts "gemini-3.8--tts-");
  s29_pb "gem38-16" (A.is_gemini_38 "gemini-3.8--tts-");
  s29_pb "gem17" (A.is_gemini_38_tts "gemini-3.8-a-b-c-tts");
  s29_pb "gem38-17" (A.is_gemini_38 "gemini-3.8-a-b-c-tts");
  s29_pb "gem18" (A.is_gemini_38_tts "gemini-3.8-\xff-tts");
  s29_pb "gem38-18" (A.is_gemini_38 "gemini-3.8-\xff-tts");
  s29_pb "gem19" (A.is_gemini_38_tts "gemini-3.8--tts-x");
  s29_pb "gem38-19" (A.is_gemini_38 "gemini-3.8--tts-x");
  s29_pb "gem20" (A.is_gemini_38_tts "gemini-3.8- -tts");
  s29_pb "gem38-20" (A.is_gemini_38 "gemini-3.8- -tts");
  s29_pu "cu-base-openai-speech" (s29_full ~route:"openai-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-base-google-speech" (s29_full ~route:"google-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-base-elevenlabs-speech" (s29_full ~route:"elevenlabs-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-base-cartesia-speech" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-base-deepgram-speech" (s29_full ~route:"deepgram-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-base-xai-speech" (s29_full ~route:"xai-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-base-unknown" (s29_full ~route:"unknown" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-base-" (s29_full ~route:"" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-lang" (s29_full ~language:(Some "en") ~route:"openai-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:true ~instructions:(Some "i") ~voice:(Some "v") ~stream:true ());
  s29_pu "cu-oa-lang-allowed" (s29_full ~language:(Some "en") ~language_allowed:true ~route:"openai-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-lang-explicit-none" (s29_full ~language:None ~route:"openai-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-lang-empty" (s29_full ~language:(Some "") ~route:"openai-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "x03-oa-allowed-format" (s29_full ~language:(Some "en") ~language_allowed:true ~route:"openai-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-mp3" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "mp3") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-opus" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "opus") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-aac" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "aac") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-flac" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "flac") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-wav" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "wav") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-pcm" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "pcm") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-MP3" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "MP3") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-oa-fmt-ogg" (s29_full ~route:"openai-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-gg-all" (s29_full ~speed:(Some 1.5) ~route:"google-speech" ~model:"gemini-3.8-x-tts" ~format:(Some "pcm") ~timestamps:true ~instructions:(Some "i") ~voice:None ~stream:false ());
  s29_pu "cu-gg-speed-nan" (s29_full ~speed:(Some nan) ~route:"google-speech" ~model:"m" ~format:None ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-gg-speed-explicit-none" (s29_full ~speed:None ~route:"google-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "x04-gg-speed-zero" (s29_full ~speed:(Some 0.) ~route:"google-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-gg-ts" (s29_full ~route:"google-speech" ~model:"gemini-3.8-x-tts" ~format:(Some "pcm") ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-gg-pcm-gem-nostream" (s29_full ~route:"google-speech" ~model:"gemini-3.8-x-tts" ~format:(Some "pcm") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-gg-pcm-gem-stream" (s29_full ~route:"google-speech" ~model:"gemini-3.8-x-tts" ~format:(Some "pcm") ~timestamps:false ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-gg-pcm-other" (s29_full ~route:"google-speech" ~model:"other" ~format:(Some "pcm") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-gg-wav" (s29_full ~route:"google-speech" ~model:"m" ~format:(Some "wav") ~timestamps:false ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-el-instr" (s29_full ~route:"elevenlabs-speech" ~model:"m" ~format:(Some "wav") ~timestamps:true ~instructions:(Some "") ~voice:None ~stream:true ());
  s29_pu "cu-el-stream-wav" (s29_full ~route:"elevenlabs-speech" ~model:"m" ~format:(Some "wav") ~timestamps:false ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-el-nostream-wav" (s29_full ~route:"elevenlabs-speech" ~model:"m" ~format:(Some "wav") ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-el-stream-mp3" (s29_full ~route:"elevenlabs-speech" ~model:"m" ~format:(Some "mp3") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "x05-el-stream-none" (s29_full ~route:"elevenlabs-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-ca-pcm-stream" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "pcm") ~timestamps:false ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-ca-wav-stream" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "wav") ~timestamps:false ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-ca-mp3-ts" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "mp3") ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-ca-wav-plain" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "wav") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-ca-none-stream" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-ca-ogg-plain" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-ca-ogg-stream" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-ca-empty" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "") ~timestamps:false ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-ca-pcm-ts" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "pcm") ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-ca-instr-first" (s29_full ~route:"cartesia-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:true ~instructions:(Some "i") ~voice:None ~stream:true ());
  s29_pu "cu-dg-all" (s29_full ~language:(Some "en") ~route:"deepgram-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:true ~instructions:(Some "i") ~voice:(Some "v") ~stream:true ());
  s29_pu "cu-dg-lang" (s29_full ~language:(Some "en") ~route:"deepgram-speech" ~model:"m" ~format:None ~timestamps:true ~instructions:(Some "i") ~voice:None ~stream:false ());
  s29_pu "cu-dg-instr" (s29_full ~route:"deepgram-speech" ~model:"m" ~format:None ~timestamps:true ~instructions:(Some "i") ~voice:None ~stream:false ());
  s29_pu "cu-dg-ts" (s29_full ~route:"deepgram-speech" ~model:"m" ~format:(Some "ogg") ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "x06-dg-voice-empty" (s29_full ~route:"deepgram-speech" ~model:"m" ~format:None ~timestamps:false ~instructions:None ~voice:(Some "") ~stream:false ());
  s29_pu "cu-xai-fmt-mp3" (s29_full ~route:"xai-speech" ~model:"m" ~format:(Some "mp3") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-xai-fmt-wav" (s29_full ~route:"xai-speech" ~model:"m" ~format:(Some "wav") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-xai-fmt-pcm" (s29_full ~route:"xai-speech" ~model:"m" ~format:(Some "pcm") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-xai-fmt-mulaw" (s29_full ~route:"xai-speech" ~model:"m" ~format:(Some "mulaw") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-xai-fmt-alaw" (s29_full ~route:"xai-speech" ~model:"m" ~format:(Some "alaw") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-xai-fmt-opus" (s29_full ~route:"xai-speech" ~model:"m" ~format:(Some "opus") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-xai-fmt-" (s29_full ~route:"xai-speech" ~model:"m" ~format:(Some "") ~timestamps:true ~instructions:None ~voice:None ~stream:true ());
  s29_pu "cu-xai-instr-first" (s29_full ~route:"xai-speech" ~model:"m" ~format:(Some "opus") ~timestamps:false ~instructions:(Some "i") ~voice:None ~stream:false ());
  s29_pu "cu-provider-override" (s29_full ~provider:"custom" ~route:"openai-speech" ~model:"m" ~format:None ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-provider-empty" (s29_full ~provider:"" ~route:"openai-speech" ~model:"m" ~format:None ~timestamps:true ~instructions:None ~voice:None ~stream:false ());
  s29_pu "cu-unknown-all" (s29_full ~speed:(Some 1.) ~language:(Some "en") ~route:"mystery" ~model:"gemini-3.8-x-tts" ~format:(Some "ogg") ~timestamps:true ~instructions:(Some "i") ~voice:(Some "v") ~stream:true ());
  s29_pu "cu-wrap-google-pcm-gem" (A.check_unsupported ~route:"google-speech" ~model:"gemini-3.8-x-tts" ~format:(Some "pcm") ~timestamps:false ~instructions:None ~voice:None ~stream:false);
  s29_pu "cu-wrap-openai-ts" (A.check_unsupported ~route:"openai-speech" ~model:"m" ~format:None ~timestamps:true ~instructions:None ~voice:None ~stream:false);
  s29_pu "cu-wrap-deepgram-ts" (A.check_unsupported ~route:"deepgram-speech" ~model:"m" ~format:None ~timestamps:true ~instructions:None ~voice:None ~stream:false);
  s29_pu "x07-wrap-cartesia-wav-stream" (A.check_unsupported ~route:"cartesia-speech" ~model:"m" ~format:(Some "wav") ~timestamps:false ~instructions:None ~voice:None ~stream:true);
  s29_pb "vs00" (A.valid_speed None);
  s29_pb "vs01" (A.valid_speed (Some 1.));
  s29_pb "vs02" (A.valid_speed (Some 0.));
  s29_pb "vs03" (A.valid_speed (Some (-0.)));
  s29_pb "vs04" (A.valid_speed (Some (-1.)));
  s29_pb "vs05" (A.valid_speed (Some nan));
  s29_pb "vs06" (A.valid_speed (Some infinity));
  s29_pb "vs07" (A.valid_speed (Some neg_infinity));
  s29_pb "vs08" (A.valid_speed (Some 1e-320));
  s29_pb "vs09" (A.valid_speed (Some 4.9e-324));
  s29_pfo "puh00" (A.parse_usage_header None);
  s29_pfo "puh01" (A.parse_usage_header (Some ""));
  s29_pfo "puh02" (A.parse_usage_header (Some " "));
  s29_pfo "puh03" (A.parse_usage_header (Some "\x09\x0a\x0d\x0c"));
  s29_pfo "puh04" (A.parse_usage_header (Some "5"));
  s29_pfo "puh05" (A.parse_usage_header (Some " 5 "));
  s29_pfo "puh06" (A.parse_usage_header (Some "+5"));
  s29_pfo "puh07" (A.parse_usage_header (Some "-5"));
  s29_pfo "puh08" (A.parse_usage_header (Some "-0"));
  s29_pfo "puh09" (A.parse_usage_header (Some "0"));
  s29_pfo "puh10" (A.parse_usage_header (Some ".5"));
  s29_pfo "puh11" (A.parse_usage_header (Some "5."));
  s29_pfo "puh12" (A.parse_usage_header (Some "1e3"));
  s29_pfo "puh13" (A.parse_usage_header (Some "1E-3"));
  s29_pfo "puh14" (A.parse_usage_header (Some "0x1p4"));
  s29_pfo "puh15" (A.parse_usage_header (Some "0x10"));
  s29_pfo "puh16" (A.parse_usage_header (Some "1_000"));
  s29_pfo "puh17" (A.parse_usage_header (Some "_1"));
  s29_pfo "puh18" (A.parse_usage_header (Some "1_"));
  s29_pfo "puh19" (A.parse_usage_header (Some "inf"));
  s29_pfo "puh20" (A.parse_usage_header (Some "Infinity"));
  s29_pfo "puh21" (A.parse_usage_header (Some "-inf"));
  s29_pfo "puh22" (A.parse_usage_header (Some "nan"));
  s29_pfo "puh23" (A.parse_usage_header (Some "nan(123)"));
  s29_pfo "puh24" (A.parse_usage_header (Some "5 5"));
  s29_pfo "puh25" (A.parse_usage_header (Some "5x"));
  s29_pfo "puh26" (A.parse_usage_header (Some "x5"));
  s29_pfo "puh27" (A.parse_usage_header (Some "\x0b5"));
  s29_pfo "puh28" (A.parse_usage_header (Some "\x0b 5"));
  s29_pfo "puh29" (A.parse_usage_header (Some "5\x0b"));
  s29_pfo "puh30" (A.parse_usage_header (Some "1e999"));
  s29_pfo "puh31" (A.parse_usage_header (Some "1e-999"));
  s29_pfo "puh32" (A.parse_usage_header (Some "-1e-999"));
  s29_pfo "puh33" (A.parse_usage_header (Some "0.1"));
  s29_pfo "puh34" (A.parse_usage_header (Some "  +0x1.8p1  "));
  s29_pfo "puh35" (A.parse_usage_header (Some "5\x0a5"));
  s29_pfo "puh36" (A.parse_usage_header (Some "."));
  s29_pfo "puh37" (A.parse_usage_header (Some "+"));
  s29_pfo "puh38" (A.parse_usage_header (Some "e5"));
  s29_pfo "puh39" (A.parse_usage_header (Some "1e"));
  s29_pfo "puh40" (A.parse_usage_header (Some "1e+"));
  s29_pfo "puh41" (A.parse_usage_header (Some "0b101"));
  s29_pfo "puh42" (A.parse_usage_header (Some "0o17"));
  s29_pfo "puh43" (A.parse_usage_header (Some "1_000.5"));
  s29_pfo "puh44" (A.parse_usage_header (Some "0x1p-2"));
  s29_pfo "puh45" (A.parse_usage_header (Some "5e-324"));
  s29_pfo "puh46" (A.parse_usage_header (Some "2.5e-324"));
  s29_pfo "puh47" (A.parse_usage_header (Some "0x1.fffffffffffffp1023"));
  s29_pfo "puh48" (A.parse_usage_header (Some "9007199254740993"));
  s29_pfo "puh49" (A.parse_usage_header (Some "1e308"));
  s29_pfo "puh50" (A.parse_usage_header (Some "1.7976931348623157e308"));
  s29_pe "cof00" (A.classify_openai_frame "");
  s29_pe "cof01" (A.classify_openai_frame "not json");
  s29_pe "cof02" (A.classify_openai_frame "{");
  s29_pe "cof03" (A.classify_openai_frame "null");
  s29_pe "cof04" (A.classify_openai_frame "[]");
  s29_pe "cof05" (A.classify_openai_frame "123");
  s29_pe "cof06" (A.classify_openai_frame "\"x\"");
  s29_pe "cof07" (A.classify_openai_frame "{}");
  s29_pe "cof08" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"aGVsbG8=\"}");
  s29_pe "cof09" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"\"}");
  s29_pe "cof10" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"===\"}");
  s29_pe "cof11" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"a-b_c\"}");
  s29_pe "cof12" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"a b\"}");
  s29_pe "cof13" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"a\\nb\"}");
  s29_pe "cof14" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\"}");
  s29_pe "cof15" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":123}");
  s29_pe "cof16" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":null}");
  s29_pe "cof17" (A.classify_openai_frame "{\"type\":\"speech.audio.done\"}");
  s29_pe "cof18" (A.classify_openai_frame "{\"type\":123,\"audio\":\"!!!\"}");
  s29_pe "cof19" (A.classify_openai_frame "{\"audio\":\"!!!\"}");
  s29_pe "cof20" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"type\":\"other\",\"audio\":\"!!!\"}");
  s29_pe "cof21" (A.classify_openai_frame "{\"type\":\"other\",\"type\":\"speech.audio.delta\",\"audio\":\"!!!\"}");
  s29_pe "cof22" (A.classify_openai_frame "{/*c*/\"type\":\"speech.audio.delta\",\"audio\":\"QUJD\",}");
  s29_pe "cof23" (A.classify_openai_frame "\xef\xbb\xbf{\"type\":\"speech.audio.delta\",\"audio\":\"QUJD\"}");
  s29_pe "cof24" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"\xc3\xa9\"}");
  s29_pe "cof25" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"+/\"}");
  s29_pe "cof26" (A.classify_openai_frame "{\"type\":\"speech.audio.delta\",\"audio\":\"QUJDRA\"}");
  s29_pe "ccf00" (A.classify_cartesia_frame "");
  s29_pe "ccf01" (A.classify_cartesia_frame "not json");
  s29_pe "ccf02" (A.classify_cartesia_frame "null");
  s29_pe "ccf03" (A.classify_cartesia_frame "[]");
  s29_pe "ccf04" (A.classify_cartesia_frame "{}");
  s29_pe "ccf05" (A.classify_cartesia_frame "{\"type\":\"error\",\"title\":\"T\",\"message\":\"M\"}");
  s29_pe "ccf06" (A.classify_cartesia_frame "{\"type\":\"error\"}");
  s29_pe "ccf07" (A.classify_cartesia_frame "{\"type\":\"error\",\"title\":1,\"message\":null}");
  s29_pe "ccf08" (A.classify_cartesia_frame "{\"type\":\"error\",\"title\":\"\",\"message\":\"\"}");
  s29_pe "ccf09" (A.classify_cartesia_frame "{\"type\":\"Error\",\"title\":\"T\"}");
  s29_pe "ccf10" (A.classify_cartesia_frame "{\"type\":\"data\",\"title\":\"T\"}");
  s29_pe "ccf11" (A.classify_cartesia_frame "{\"type\":\"error\",\"title\":\"a\",\"title\":\"b\",\"message\":\"m\"}");
  s29_pe "ccf12" (A.classify_cartesia_frame "{\"type\":\"error\",\"message\":\"\xff\"}");
  s29_pe "ccf13" (A.classify_cartesia_frame "{\"type\":\"error\",\"title\":\"%s %d\",\"message\":\"100%\"}");
  s29_pe "cgb00" (A.classify_google_body "");
  s29_pe "cgb01" (A.classify_google_body "not json");
  s29_pe "cgb02" (A.classify_google_body "null");
  s29_pe "cgb03" (A.classify_google_body "{}");
  s29_pe "cgb04" (A.classify_google_body "{\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}");
  s29_pe "cgb05" (A.classify_google_body "{\"promptFeedback\":{\"blockReason\":null}}");
  s29_pe "cgb06" (A.classify_google_body "{\"promptFeedback\":{\"blockReason\":0}}");
  s29_pe "cgb07" (A.classify_google_body "{\"promptFeedback\":{}}");
  s29_pe "cgb08" (A.classify_google_body "{\"promptFeedback\":\"blockReason\"}");
  s29_pe "cgb09" (A.classify_google_body "{\"promptFeedback\":[{\"blockReason\":1}]}");
  s29_pe "cgb10" (A.classify_google_body "{\"promptFeedback\":null}");
  s29_pe "cgb11" (A.classify_google_body "{\"candidates\":[]}");
  s29_pe "cgb12" (A.classify_google_body "{\"promptFeedback\":{\"blockReason\":\"X\"},\"promptFeedback\":{}}");
  s29_pe "cgb13" (A.classify_google_body "{\"promptFeedback\":{\"blockReason\":false}}");
  s29_pr "prec00" (A.parse_record "");
  s29_pr "prec01" (A.parse_record "not json");
  s29_pr "prec02" (A.parse_record "null");
  s29_pr "prec03" (A.parse_record "[]");
  s29_pr "prec04" (A.parse_record "123");
  s29_pr "prec05" (A.parse_record "\"x\"");
  s29_pr "prec06" (A.parse_record "{}");
  s29_pr "prec07" (A.parse_record "{\"audio_base64\":\"QUJD\"}");
  s29_pr "prec08" (A.parse_record "{\"audio_base64\":123}");
  s29_pr "prec09" (A.parse_record "{\"audio_base64\":\"QQ==\",\"alignment\":{\"characters\":[\"a\",\"b\"],\"character_start_times_seconds\":[0,0.5],\"character_end_times_seconds\":[0.5,1]}}");
  s29_pr "prec10" (A.parse_record "{\"alignment\":{\"characters\":[\"a\",1,\"b\",null,\"c\"],\"character_start_times_seconds\":[0,\"x\",2],\"character_end_times_seconds\":[1]}}");
  s29_pr "prec11" (A.parse_record "{\"alignment\":{\"characters\":[\"a\"],\"character_start_times_seconds\":[1e999,-0],\"character_end_times_seconds\":[-0.0]}}");
  s29_pr "prec12" (A.parse_record "{\"alignment\":\"nope\"}");
  s29_pr "prec13" (A.parse_record "{\"alignment\":null}");
  s29_pr "prec14" (A.parse_record "{\"alignment\":{\"characters\":\"ab\"}}");
  s29_pr "prec15" (A.parse_record "{\"alignment\":{\"characters\":[],\"character_start_times_seconds\":[1]}}");
  s29_pr "prec16" (A.parse_record "{\"audio_base64\":\"a\",\"audio_base64\":\"b\"}");
  s29_pr "prec17" (A.parse_record "{\"alignment\":{\"characters\":[\"\\u00e9\",\"\\ud83d\\ude00\"]}}");
  s29_pr "prec18" (A.parse_record "{\"alignment\":{\"characters\":[[\"a\"],\"b\"],\"character_start_times_seconds\":[true,2],\"character_end_times_seconds\":[3,4,5]}}");
  s29_pr "prec19" (A.parse_record "{\"alignment\":{\"characters\":[\"a\",\"b\"],\"character_start_times_seconds\":\"nope\"}}");
  s29_show_chunks "ch-empty" [];
  s29_show_chunks "ch-one" [ "{\"audio_base64\":\"QQ==\"}\x0a" ];
  s29_show_chunks "ch-no-newline" [ "{\"audio_base64\":\"QQ==\"}" ];
  s29_show_chunks "ch-split" [ "{\"audio_base64\":"; "\"QQ==\"}\x0a{\"audio_"; "base64\":\"Qg==\"}\x0a" ];
  s29_show_chunks "ch-multi" [ "{\"audio_base64\":\"QQ==\"}\x0a{\"audio_base64\":\"Qg==\"}\x0a" ];
  s29_show_chunks "ch-blank-lines" [ "\x0a  \x0a\x09\x0a{\"audio_base64\":\"QQ==\"}\x0a\x0a" ];
  s29_show_chunks "ch-crlf" [ "{\"audio_base64\":\"QQ==\"}\x0d\x0a" ];
  s29_show_chunks "ch-spaces" [ "  {\"audio_base64\":\"QQ==\"}  \x0a" ];
  s29_show_chunks "ch-vt" [ "\x0b{\"audio_base64\":\"QQ==\"}\x0a" ];
  s29_show_chunks "ch-bad-then-good" [ "not json\x0a{\"audio_base64\":\"QQ==\"}\x0a{\"bad\"\x0a{\"audio_base64\":\"Qg==\"}\x0a" ];
  s29_show_chunks "ch-nonobject" [ "null\x0a123\x0a" ];
  s29_show_chunks "ch-trailing-partial" [ "{\"audio_base64\":\"QQ==\"}\x0a{\"audio_base64\":\"Qg==\"}" ];
  s29_show_chunks "ch-empty-chunks" [ ""; ""; "{\"audio_base64\":\"QQ==\"}\x0a"; "" ];
  s29_show_chunks "x08-ch-cr-split" [ "{\"audio_base64\":\"QQ==\"}\x0d"; "\x0a" ];
  s29_show_chunks "x09-ch-ff-line" [ "{\"audio_base64\":\"QQ==\"}\x0c\x0a" ];
  s29_show_chunks "x10-ch-blank-between" [ "{\"audio_base64\":\"QQ==\"}\x0a\x0a\x0a{\"audio_base64\":\"Qg==\"}\x0a" ];
  s29_p "events-empty" (String.concat "," (A.event_types_of_records []))
let () = slice29_ai_speech_run ()
