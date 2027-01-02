#!/usr/bin/env python3
"""Generate slice29_ai_speech_{oracle,rattle}.inc from one scenario
table (probe scenarios + x01-x24 counterexamples), so the two
drivers mirror case for case. Rerun after editing scenarios."""
import os

HERE = os.path.dirname(os.path.abspath(__file__))


def esc(b: bytes) -> str:
    out = []
    for c in b:
        if c == 0x22:
            out.append('\\"')
        elif c == 0x5C:
            out.append("\\\\")
        elif 0x20 <= c < 0x7F:
            out.append(chr(c))
        else:
            out.append("\\x%02x" % c)
    return "".join(out)


def ml_str(b):
    if isinstance(b, str):
        b = b.encode()
    return '"%s"' % esc(b)


def rt_str(b):
    if isinstance(b, str):
        b = b.encode()
    return 'b"%s"' % esc(b)


def ml_opt(b):
    return "None" if b is None else "(Some %s)" % ml_str(b)


def rt_opt(b):
    return "None" if b is None else "Some(&%s[..])" % rt_str(b)


def ml_float(f):
    return {"nan": "nan", "inf": "infinity", "-inf": "neg_infinity"}.get(f, f)


def rt_float(f):
    return {"nan": "f64::NAN", "inf": "f64::INFINITY",
            "-inf": "f64::NEG_INFINITY"}.get(f, f)


cases = []  # (kind, label, oracle_expr, rattle_expr)


def add(kind, label, ml, rt):
    cases.append((kind, label, ml, rt))


# mime_of_format
for f in ["wav", "pcm", "opus", "aac", "flac", "mp3", "", "WAV", "Mp3",
          "ogg", "mulaw", " wav", "wav "]:
    add("p", "mime-" + f, f"(A.mime_of_format {ml_str(f)})",
        f"&ai_speech::mime_of_format({rt_str(f)})")

# describe_openai
for label, fmt, native in [
        ("oa-none-none", None, None), ("oa-wav-none", "wav", None),
        ("oa-pcm-none", "pcm", None), ("oa-wav-pcm", "wav", "pcm"),
        ("oa-pcm-wav", "pcm", "wav"), ("oa-none-empty", None, ""),
        ("oa-empty-none", "", None), ("oa-PCM", "PCM", None),
        ("oa-unknown", "ogg", None)]:
    add("pd", label,
        f"(A.describe_openai ~format:{ml_opt(fmt)} ~native_format:{ml_opt(native)})",
        f"&ai_speech::describe_openai({rt_opt(fmt)}, {rt_opt(native)})")

# describe_deepgram matrix + rates
encs = [None, "linear16", "mulaw", "alaw", "mp3", "wav", "", "LINEAR16", "opus"]
conts = [None, "none", "wav", "WAV", "", "ogg"]
for ei, enc in enumerate(encs):
    for ci, cont in enumerate(conts):
        add("pd", f"dg-e{ei}-c{ci}",
            f"(A.describe_deepgram ~encoding:{ml_opt(enc)} ~container:{ml_opt(cont)} ~sample_rate:None)",
            f"&ai_speech::describe_deepgram({rt_opt(enc)}, {rt_opt(cont)}, None)")
for label, enc, cont, rate in [
        ("dg-rate0", "linear16", "none", 0),
        ("dg-rate-neg", "mulaw", "none", -5),
        ("dg-rate-ignored-wav", "linear16", "wav", 12345),
        ("dg-rate-ignored-mp3", "mp3", None, 12345),
        ("x01-dg-container-none-space", "linear16", "none ", None),
        ("x02-dg-container-None", "linear16", "None", None)]:
    ml_rate = "None" if rate is None else f"(Some ({rate}))"
    rt_rate = "None" if rate is None else f"Some({rate})"
    add("pd", label,
        f"(A.describe_deepgram ~encoding:{ml_opt(enc)} ~container:{ml_opt(cont)} ~sample_rate:{ml_rate})",
        f"&ai_speech::describe_deepgram({rt_opt(enc)}, {rt_opt(cont)}, {rt_rate})")

# sample_rate_of_mime
srms = [None, "", "audio/L16;codec=pcm;rate=24000", "audio/L16;rate=8000",
        "RATE=16000", "Rate=11025", "xrate=123", "rate=", "rate=;rate=16000",
        "rate=abc;rate=16000", "rate=-5", "rate= 5", "rate=+5",
        "rate=0016000x", "rate=16000.5", "rate=0",
        "rate=4611686018427387903", "rate=4611686018427387904",
        "rate=99999999999999999999999", "rate=00000000000000000000000001",
        "rat=5", "rate", "rate=5rate=6", "audio/wav; rate =8000",
        b"\xffrate=42", "rate=5;rate=", "rate==5", "raterate=7"]
for i, m in enumerate(srms):
    add("pio", f"srm{i:02d}", f"(A.sample_rate_of_mime {ml_opt(m)})",
        f"ai_speech::sample_rate_of_mime({rt_opt(m)})")

# describe_google
ggs = [None, "", "audio/wav", "AUDIO/WAV", " audio/wav ; rate=8000",
       "audio/wav;rate=0", "audio/wav;rate=", "audio/wav;rate=99999999999999999",
       "audio/L16;codec=pcm;rate=16000", "Audio/PCM", " audio/mpeg ",
       b"\x0baudio/wav\x0b", b"\x0caudio/wav\x0c", "audio/wavx",
       ";rate=4000", "audio/wav;RATE=22050", "text/plain;rate=1;rate=2",
       b"\xff\xfe", "audio/wav;", "audio/wav ;x", ";audio/wav"]
for i, m in enumerate(ggs):
    add("pd", f"gg{i:02d}", f"(A.describe_google ~mime_type:{ml_opt(m)})",
        f"&ai_speech::describe_google({rt_opt(m)})")

# provider_of_route
for r in ["openai-speech", "google-speech", "elevenlabs-speech",
          "cartesia-speech", "deepgram-speech", "xai-speech", "", "openai",
          "OpenAI-speech", "custom-route"]:
    add("p", "prov-" + r, f"(A.provider_of_route {ml_str(r)})",
        f"&ai_speech::provider_of_route({rt_str(r)})")

# is_gemini_38_tts + alias
gems = ["", "gemini-3.8-", "gemini-3.8-tts", "gemini-3.8--tts",
        "gemini-3.8-x-tts", "gemini-3.8-x-tts-hd", "gemini-3.8-x-ttsfoo",
        "gemini-3.8-x-ttsfoo-tts", "gemini-3.8-x-tt", "gemini-3.8-x-tt-tts",
        "gemini-3.8-tts-tts", "gemini-3.80-x-tts", "gemini-3.8",
        "GEMINI-3.8-x-tts", "gemini-3.8-X-TTS", "xgemini-3.8-x-tts",
        "gemini-3.8--tts-", "gemini-3.8-a-b-c-tts", b"gemini-3.8-\xff-tts",
        "gemini-3.8--tts-x", "gemini-3.8- -tts"]
for i, m in enumerate(gems):
    add("pb", f"gem{i:02d}", f"(A.is_gemini_38_tts {ml_str(m)})",
        f"ai_speech::is_gemini_38_tts({rt_str(m)})")
    add("pb", f"gem38-{i:02d}", f"(A.is_gemini_38 {ml_str(m)})",
        f"ai_speech::is_gemini_38({rt_str(m)})")


# check_unsupported_full. speed/language: "omit" | None (explicit
# absent) | value. provider: "omit" | string.
def query_case(label, route, model="m", format=None, timestamps=False,
               instructions=None, voice=None, stream=False,
               speed="omit", language="omit", provider="omit",
               language_allowed="omit"):
    ml = []
    if speed != "omit":
        ml.append("~speed:" + ("None" if speed is None
                               else f"(Some {ml_float(speed)})"))
    if language != "omit":
        ml.append("~language:" + ("None" if language is None
                                  else f"(Some {ml_str(language)})"))
    if provider != "omit":
        ml.append(f"~provider:{ml_str(provider)}")
    if language_allowed != "omit":
        ml.append("~language_allowed:" + str(language_allowed).lower())
    ml += [f"~route:{ml_str(route)}", f"~model:{ml_str(model)}",
           f"~format:{ml_opt(format)}",
           "~timestamps:" + str(timestamps).lower(),
           f"~instructions:{ml_opt(instructions)}",
           f"~voice:{ml_opt(voice)}",
           "~stream:" + str(stream).lower(), "()"]
    rt_speed = ("None" if speed == "omit" else "Some(None)" if speed is None
                else f"Some(Some({rt_float(speed)}))")
    rt_lang = ("None" if language == "omit" else "Some(None)"
               if language is None
               else f"Some(Some({rt_str(language)}.to_vec()))")
    rt_prov = ("None" if provider == "omit"
               else f"Some({rt_str(provider)}.to_vec())")
    rt_allowed = "false" if language_allowed == "omit" \
        else str(language_allowed).lower()
    rt = (f"&ai_speech::check_unsupported_full(&s29_query({rt_speed}, "
          f"{rt_lang}, {rt_prov}, {rt_allowed}, {rt_str(route)}, "
          f"{rt_str(model)}, {rt_opt(format)}, "
          f"{str(timestamps).lower()}, {rt_opt(instructions)}, "
          f"{rt_opt(voice)}, {str(stream).lower()}))")
    add("pu", label, "(s29_full " + " ".join(ml) + ")", rt)


for r in ["openai-speech", "google-speech", "elevenlabs-speech",
          "cartesia-speech", "deepgram-speech", "xai-speech", "unknown", ""]:
    query_case("cu-base-" + r, r)
query_case("cu-oa-lang", "openai-speech", format="ogg", timestamps=True,
           instructions="i", voice="v", stream=True, language="en")
query_case("cu-oa-lang-allowed", "openai-speech", format="ogg",
           timestamps=True, language="en", language_allowed=True)
query_case("cu-oa-lang-explicit-none", "openai-speech", language=None)
query_case("cu-oa-lang-empty", "openai-speech", language="")
query_case("x03-oa-allowed-format", "openai-speech", format="ogg",
           language="en", language_allowed=True)
for f in ["mp3", "opus", "aac", "flac", "wav", "pcm", "MP3", "", "ogg"]:
    query_case("cu-oa-fmt-" + f, "openai-speech", format=f)
query_case("cu-gg-all", "google-speech", model="gemini-3.8-x-tts",
           format="pcm", timestamps=True, instructions="i", speed="1.5")
query_case("cu-gg-speed-nan", "google-speech", timestamps=True, speed="nan")
query_case("cu-gg-speed-explicit-none", "google-speech", speed=None)
query_case("x04-gg-speed-zero", "google-speech", speed="0.")
query_case("cu-gg-ts", "google-speech", model="gemini-3.8-x-tts",
           format="pcm", timestamps=True)
query_case("cu-gg-pcm-gem-nostream", "google-speech",
           model="gemini-3.8-x-tts", format="pcm")
query_case("cu-gg-pcm-gem-stream", "google-speech",
           model="gemini-3.8-x-tts", format="pcm", stream=True)
query_case("cu-gg-pcm-other", "google-speech", model="other", format="pcm")
query_case("cu-gg-wav", "google-speech", format="wav", stream=True)
query_case("cu-el-instr", "elevenlabs-speech", format="wav",
           timestamps=True, instructions="", stream=True)
query_case("cu-el-stream-wav", "elevenlabs-speech", format="wav", stream=True)
query_case("cu-el-nostream-wav", "elevenlabs-speech", format="wav",
           timestamps=True)
query_case("cu-el-stream-mp3", "elevenlabs-speech", format="mp3",
           timestamps=True, stream=True)
query_case("x05-el-stream-none", "elevenlabs-speech", stream=True)
for tag, fmt, ts, st in [("pcm-stream", "pcm", False, True),
                         ("wav-stream", "wav", False, True),
                         ("mp3-ts", "mp3", True, False),
                         ("wav-plain", "wav", False, False),
                         ("none-stream", None, False, True),
                         ("ogg-plain", "ogg", False, False),
                         ("ogg-stream", "ogg", True, True),
                         ("empty", "", False, False),
                         ("pcm-ts", "pcm", True, False)]:
    query_case("cu-ca-" + tag, "cartesia-speech", format=fmt,
               timestamps=ts, stream=st)
query_case("cu-ca-instr-first", "cartesia-speech", format="ogg",
           timestamps=True, instructions="i", stream=True)
query_case("cu-dg-all", "deepgram-speech", format="ogg", timestamps=True,
           instructions="i", voice="v", stream=True, language="en")
query_case("cu-dg-lang", "deepgram-speech", timestamps=True,
           instructions="i", language="en")
query_case("cu-dg-instr", "deepgram-speech", timestamps=True,
           instructions="i")
query_case("cu-dg-ts", "deepgram-speech", format="ogg", timestamps=True)
query_case("x06-dg-voice-empty", "deepgram-speech", voice="")
for f in ["mp3", "wav", "pcm", "mulaw", "alaw", "opus", ""]:
    query_case("cu-xai-fmt-" + f, "xai-speech", format=f, timestamps=True,
               stream=True)
query_case("cu-xai-instr-first", "xai-speech", format="opus",
           instructions="i")
query_case("cu-provider-override", "openai-speech", timestamps=True,
           provider="custom")
query_case("cu-provider-empty", "openai-speech", timestamps=True,
           provider="")
query_case("cu-unknown-all", "mystery", model="gemini-3.8-x-tts",
           format="ogg", timestamps=True, instructions="i", voice="v",
           stream=True, speed="1.", language="en")

# check_unsupported wrapper
for label, route, model, fmt, ts, instr, voice, stream in [
        ("cu-wrap-google-pcm-gem", "google-speech", "gemini-3.8-x-tts",
         "pcm", False, None, None, False),
        ("cu-wrap-openai-ts", "openai-speech", "m", None, True, None,
         None, False),
        ("cu-wrap-deepgram-ts", "deepgram-speech", "m", None, True, None,
         None, False),
        ("x07-wrap-cartesia-wav-stream", "cartesia-speech", "m", "wav",
         False, None, None, True)]:
    add("pu", label,
        f"(A.check_unsupported ~route:{ml_str(route)} ~model:{ml_str(model)} "
        f"~format:{ml_opt(fmt)} ~timestamps:{str(ts).lower()} "
        f"~instructions:{ml_opt(instr)} ~voice:{ml_opt(voice)} "
        f"~stream:{str(stream).lower()})",
        f"&ai_speech::check_unsupported({rt_str(route)}, {rt_str(model)}, "
        f"{rt_opt(fmt)}, {str(ts).lower()}, {rt_opt(instr)}, "
        f"{rt_opt(voice)}, {str(stream).lower()})")

# valid_speed
for i, s in enumerate([None, "1.", "0.", "(-0.)", "(-1.)", "nan", "inf",
                       "-inf", "1e-320", "4.9e-324"]):
    ml = "None" if s is None else f"(Some {ml_float(s)})"
    rt_s = {"(-0.)": "-0.0", "(-1.)": "-1.0"}.get(s, s)
    rt = "None" if s is None else f"Some({rt_float(rt_s)})"
    add("pb", f"vs{i:02d}", f"(A.valid_speed {ml})",
        f"ai_speech::valid_speed({rt})")

# parse_usage_header
puhs = [None, "", " ", "\t\n\r\x0c", "5", " 5 ", "+5", "-5", "-0", "0",
        ".5", "5.", "1e3", "1E-3", "0x1p4", "0x10", "1_000", "_1", "1_",
        "inf", "Infinity", "-inf", "nan", "nan(123)", "5 5", "5x", "x5",
        "\x0b5", "\x0b 5", "5\x0b", "1e999", "1e-999", "-1e-999", "0.1",
        "  +0x1.8p1  ", "5\n5", ".", "+", "e5", "1e", "1e+",
        "0b101", "0o17", "1_000.5", "0x1p-2", "5e-324", "2.5e-324",
        "0x1.fffffffffffffp1023", "9007199254740993", "1e308",
        "1.7976931348623157e308"]
for i, v in enumerate(puhs):
    add("pfo", f"puh{i:02d}", f"(A.parse_usage_header {ml_opt(v)})",
        f"ai_speech::parse_usage_header({rt_opt(v)})")

# classify_openai_frame
cofs = ["", "not json", "{", "null", "[]", "123", '"x"', "{}",
        '{"type":"speech.audio.delta","audio":"aGVsbG8="}',
        '{"type":"speech.audio.delta","audio":""}',
        '{"type":"speech.audio.delta","audio":"==="}',
        '{"type":"speech.audio.delta","audio":"a-b_c"}',
        '{"type":"speech.audio.delta","audio":"a b"}',
        '{"type":"speech.audio.delta","audio":"a\\nb"}',
        '{"type":"speech.audio.delta"}',
        '{"type":"speech.audio.delta","audio":123}',
        '{"type":"speech.audio.delta","audio":null}',
        '{"type":"speech.audio.done"}',
        '{"type":123,"audio":"!!!"}',
        '{"audio":"!!!"}',
        '{"type":"speech.audio.delta","type":"other","audio":"!!!"}',
        '{"type":"other","type":"speech.audio.delta","audio":"!!!"}',
        '{/*c*/"type":"speech.audio.delta","audio":"QUJD",}',
        b'\xef\xbb\xbf{"type":"speech.audio.delta","audio":"QUJD"}',
        b'{"type":"speech.audio.delta","audio":"\xc3\xa9"}',
        '{"type":"speech.audio.delta","audio":"+/"}',
        '{"type":"speech.audio.delta","audio":"QUJDRA"}']
for i, f in enumerate(cofs):
    add("pe", f"cof{i:02d}", f"(A.classify_openai_frame {ml_str(f)})",
        f"&ai_speech::classify_openai_frame({rt_str(f)})")

# classify_cartesia_frame
ccfs = ["", "not json", "null", "[]", "{}",
        '{"type":"error","title":"T","message":"M"}',
        '{"type":"error"}',
        '{"type":"error","title":1,"message":null}',
        '{"type":"error","title":"","message":""}',
        '{"type":"Error","title":"T"}',
        '{"type":"data","title":"T"}',
        '{"type":"error","title":"a","title":"b","message":"m"}',
        b'{"type":"error","message":"\xff"}',
        '{"type":"error","title":"%s %d","message":"100%"}']
for i, f in enumerate(ccfs):
    add("pe", f"ccf{i:02d}", f"(A.classify_cartesia_frame {ml_str(f)})",
        f"&ai_speech::classify_cartesia_frame({rt_str(f)})")

# classify_google_body
cgbs = ["", "not json", "null", "{}",
        '{"promptFeedback":{"blockReason":"SAFETY"}}',
        '{"promptFeedback":{"blockReason":null}}',
        '{"promptFeedback":{"blockReason":0}}',
        '{"promptFeedback":{}}',
        '{"promptFeedback":"blockReason"}',
        '{"promptFeedback":[{"blockReason":1}]}',
        '{"promptFeedback":null}',
        '{"candidates":[]}',
        '{"promptFeedback":{"blockReason":"X"},"promptFeedback":{}}',
        '{"promptFeedback":{"blockReason":false}}']
for i, f in enumerate(cgbs):
    add("pe", f"cgb{i:02d}", f"(A.classify_google_body {ml_str(f)})",
        f"&ai_speech::classify_google_body({rt_str(f)})")

# parse_record
precs = ["", "not json", "null", "[]", "123", '"x"', "{}",
         '{"audio_base64":"QUJD"}',
         '{"audio_base64":123}',
         '{"audio_base64":"QQ==","alignment":{"characters":["a","b"],'
         '"character_start_times_seconds":[0,0.5],'
         '"character_end_times_seconds":[0.5,1]}}',
         '{"alignment":{"characters":["a",1,"b",null,"c"],'
         '"character_start_times_seconds":[0,"x",2],'
         '"character_end_times_seconds":[1]}}',
         '{"alignment":{"characters":["a"],'
         '"character_start_times_seconds":[1e999,-0],'
         '"character_end_times_seconds":[-0.0]}}',
         '{"alignment":"nope"}',
         '{"alignment":null}',
         '{"alignment":{"characters":"ab"}}',
         '{"alignment":{"characters":[],'
         '"character_start_times_seconds":[1]}}',
         '{"audio_base64":"a","audio_base64":"b"}',
         '{"alignment":{"characters":["\\u00e9","\\ud83d\\ude00"]}}',
         '{"alignment":{"characters":[["a"],"b"],'
         '"character_start_times_seconds":[true,2],'
         '"character_end_times_seconds":[3,4,5]}}',
         '{"alignment":{"characters":["a","b"],'
         '"character_start_times_seconds":"nope"}}']
for i, f in enumerate(precs):
    add("pr", f"prec{i:02d}", f"(A.parse_record {ml_str(f)})",
        f"&ai_speech::parse_record({rt_str(f)})")

# records_of_chunks + event_types_of_records (special form)
chunk_cases = [
    ("ch-empty", []),
    ("ch-one", ['{"audio_base64":"QQ=="}\n']),
    ("ch-no-newline", ['{"audio_base64":"QQ=="}']),
    ("ch-split", ['{"audio_base64":', '"QQ=="}\n{"audio_',
                  'base64":"Qg=="}\n']),
    ("ch-multi", ['{"audio_base64":"QQ=="}\n{"audio_base64":"Qg=="}\n']),
    ("ch-blank-lines", ['\n  \n\t\n{"audio_base64":"QQ=="}\n\n']),
    ("ch-crlf", ['{"audio_base64":"QQ=="}\r\n']),
    ("ch-spaces", ['  {"audio_base64":"QQ=="}  \n']),
    ("ch-vt", ['\x0b{"audio_base64":"QQ=="}\n']),
    ("ch-bad-then-good",
     ['not json\n{"audio_base64":"QQ=="}\n{"bad"\n'
      '{"audio_base64":"Qg=="}\n']),
    ("ch-nonobject", ['null\n123\n']),
    ("ch-trailing-partial",
     ['{"audio_base64":"QQ=="}\n{"audio_base64":"Qg=="}']),
    ("ch-empty-chunks", ['', '', '{"audio_base64":"QQ=="}\n', '']),
    ("x08-ch-cr-split", ['{"audio_base64":"QQ=="}\r', '\n']),
    ("x09-ch-ff-line", ['{"audio_base64":"QQ=="}\x0c\n']),
    ("x10-ch-blank-between",
     ['{"audio_base64":"QQ=="}\n\n\n{"audio_base64":"Qg=="}\n']),
]

ORACLE_HEAD = '''(* Slice 29 differential driver (oracle side): ai_speech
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

let s29_p l s = Printf.printf "%s %s\\n" l (s29_hex s)
let s29_pi l i = Printf.printf "%s %d\\n" l i
let s29_pb l b = Printf.printf "%s %b\\n" l b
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
'''

RATTLE_HEAD = '''// Slice 29 differential driver (Rattle side): ai_speech.
// Scenario-for-scenario mirror of
// slice29_ai_speech_oracle.inc (probe scenarios plus
// x01-x10 counterexamples). Expects the driver root to
// declare pub mod ai_speech; pub mod json; before this
// file. Prints hex so non-UTF8 bytes are exact; floats
// print as i64 bits.

use crate::ai_speech::{
    Described, Record, StreamError, Unsupported, UnsupportedQuery,
};

fn s29_hex(s: &[u8]) -> String {
    let mut out = String::new();
    for c in s {
        out.push_str(&format!("{:02x}", c));
    }
    out
}

fn s29_p(label: &str, s: &[u8]) {
    println!("{} {}", label, s29_hex(s));
}
fn s29_pi(label: &str, i: i64) {
    println!("{} {}", label, i);
}
fn s29_pb(label: &str, b: bool) {
    println!("{} {}", label, b);
}
fn s29_pf(label: &str, f: f64) {
    s29_p(label, (f.to_bits() as i64).to_string().as_bytes());
}
fn s29_pfo(label: &str, value: Option<f64>) {
    match value {
        None => s29_p(label, b"<none>"),
        Some(f) => s29_pf(label, f),
    }
}
fn s29_pio(label: &str, value: Option<i64>) {
    match value {
        None => s29_p(label, b"<none>"),
        Some(i) => s29_p(label, i.to_string().as_bytes()),
    }
}

fn s29_opt_s(value: &Option<Vec<u8>>) -> Vec<u8> {
    match value {
        None => b"<none>".to_vec(),
        Some(s) => s.clone(),
    }
}
fn s29_opt_i(value: Option<i64>) -> Vec<u8> {
    match value {
        None => b"<none>".to_vec(),
        Some(i) => i.to_string().into_bytes(),
    }
}

fn s29_join(parts: &[Vec<u8>], sep: &[u8]) -> Vec<u8> {
    let mut out: Vec<u8> = Vec::new();
    for (i, part) in parts.iter().enumerate() {
        if i > 0 {
            out.extend_from_slice(sep);
        }
        out.extend_from_slice(part);
    }
    out
}

fn s29_pd(label: &str, d: &Described) {
    let info: Vec<u8> = match &d.info {
        None => b"<none>".to_vec(),
        Some(i) => s29_join(
            &[
                i.format.clone(),
                s29_opt_s(&i.encoding),
                s29_opt_i(i.sample_rate),
                s29_opt_i(i.channels),
            ],
            b"|",
        ),
    };
    let mut out = d.media_type.clone();
    out.extend_from_slice(b" :: ");
    out.extend_from_slice(&info);
    s29_p(label, &out);
}

fn s29_pu(label: &str, value: &Option<Unsupported>) {
    match value {
        None => s29_p(label, b"<none>"),
        Some(u) => s29_p(
            label,
            &s29_join(
                &[u.operation.clone(), u.provider.clone(), u.route.clone()],
                b"|",
            ),
        ),
    }
}

fn s29_pe(label: &str, value: &Option<StreamError>) {
    let mut out: Vec<u8> = Vec::new();
    match value {
        None => out.extend_from_slice(b"<none>"),
        Some(StreamError::ProviderIncomplete) => {
            out.extend_from_slice(b"Provider_incomplete")
        }
        Some(StreamError::InvalidOutput(s)) => {
            out.extend_from_slice(b"Invalid_output:");
            out.extend_from_slice(s);
        }
        Some(StreamError::InvalidRequest(s)) => {
            out.extend_from_slice(b"Invalid_request:");
            out.extend_from_slice(s);
        }
        Some(StreamError::ContentFilter(s)) => {
            out.extend_from_slice(b"Content_filter:");
            out.extend_from_slice(s);
        }
    }
    s29_p(label, &out);
}

fn s29_pr(label: &str, value: &Option<Record>) {
    match value {
        None => s29_p(label, b"<none>"),
        Some(r) => {
            let items: Vec<Vec<u8>> = r
                .items
                .iter()
                .map(|i| {
                    let mut item = i.text.clone();
                    item.push(b'@');
                    item.extend_from_slice(
                        (i.start_seconds.to_bits() as i64)
                            .to_string()
                            .as_bytes(),
                    );
                    item.extend_from_slice(b"..");
                    item.extend_from_slice(
                        (i.end_seconds.to_bits() as i64)
                            .to_string()
                            .as_bytes(),
                    );
                    item
                })
                .collect();
            let mut out = r.audio_base64.clone();
            out.extend_from_slice(b" :: ");
            out.extend_from_slice(&s29_join(&items, b";"));
            s29_p(label, &out);
        }
    }
}

fn s29_query(
    speed: Option<Option<f64>>,
    language: Option<Option<Vec<u8>>>,
    provider: Option<Vec<u8>>,
    language_allowed: bool,
    route: &[u8],
    model: &[u8],
    format: Option<&[u8]>,
    timestamps: bool,
    instructions: Option<&[u8]>,
    voice: Option<&[u8]>,
    stream: bool,
) -> UnsupportedQuery {
    UnsupportedQuery {
        speed,
        language,
        provider,
        language_allowed,
        route: route.to_vec(),
        model: model.to_vec(),
        format: format.map(|f| f.to_vec()),
        timestamps,
        instructions: instructions.map(|s| s.to_vec()),
        voice: voice.map(|s| s.to_vec()),
        stream,
    }
}

fn s29_show_chunks(tag: &str, chunks: &[Vec<u8>]) {
    let records = ai_speech::records_of_chunks(chunks);
    s29_pi(tag, records.len() as i64);
    for (i, r) in records.iter().enumerate() {
        s29_pr(&format!("{}-r{}", tag, i), &Some(r.clone()));
    }
    let events = ai_speech::event_types_of_records(&records);
    let mut label = tag.to_string();
    label.push_str("-events");
    s29_p(&label, &s29_join(&events, b","));
}

fn slice29_ai_speech_run() {
'''

KIND_FN = {"p": "s29_p", "pb": "s29_pb", "pd": "s29_pd", "pu": "s29_pu",
           "pe": "s29_pe", "pr": "s29_pr", "pfo": "s29_pfo",
           "pio": "s29_pio"}


def main():
    ml_lines = [ORACLE_HEAD]
    rt_lines = [RATTLE_HEAD]
    for kind, label, ml, rt in cases:
        fn = KIND_FN[kind]
        ml_lines.append(f'  {fn} {ml_str(label)} {ml};')
        rt_lines.append(f'    {fn}({ml_str(label)}, {rt});')
    for tag, chunks in chunk_cases:
        ml_chunks = "[ " + "; ".join(ml_str(c) for c in chunks) + " ]" \
            if chunks else "[]"
        rt_chunks = "&vec![" + ", ".join(
            f"{rt_str(c)}.to_vec()" for c in chunks) + "]"
        ml_lines.append(f'  s29_show_chunks {ml_str(tag)} {ml_chunks};')
        rt_lines.append(f'    s29_show_chunks({ml_str(tag)}, {rt_chunks});')
    ml_lines.append(
        '  s29_p "events-empty"'
        ' (String.concat "," (A.event_types_of_records []))')
    rt_lines.append(
        '    s29_p("events-empty",'
        ' &s29_join(&ai_speech::event_types_of_records(&[]), b","));')
    rt_lines.append("}")
    with open(os.path.join(HERE, "slice29_ai_speech_oracle.inc"), "w") as f:
        f.write("\n".join(ml_lines) + "\n")
    with open(os.path.join(HERE, "slice29_ai_speech_rattle.inc"), "w") as f:
        f.write("\n".join(rt_lines) + "\n")
    print(f"{len(cases)} cases + {len(chunk_cases)} chunk cases")


if __name__ == "__main__":
    main()
