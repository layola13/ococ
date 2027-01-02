// Slice 29 differential driver (Rattle side): ai_speech.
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

    s29_p("mime-wav", &ai_speech::mime_of_format(b"wav"));
    s29_p("mime-pcm", &ai_speech::mime_of_format(b"pcm"));
    s29_p("mime-opus", &ai_speech::mime_of_format(b"opus"));
    s29_p("mime-aac", &ai_speech::mime_of_format(b"aac"));
    s29_p("mime-flac", &ai_speech::mime_of_format(b"flac"));
    s29_p("mime-mp3", &ai_speech::mime_of_format(b"mp3"));
    s29_p("mime-", &ai_speech::mime_of_format(b""));
    s29_p("mime-WAV", &ai_speech::mime_of_format(b"WAV"));
    s29_p("mime-Mp3", &ai_speech::mime_of_format(b"Mp3"));
    s29_p("mime-ogg", &ai_speech::mime_of_format(b"ogg"));
    s29_p("mime-mulaw", &ai_speech::mime_of_format(b"mulaw"));
    s29_p("mime- wav", &ai_speech::mime_of_format(b" wav"));
    s29_p("mime-wav ", &ai_speech::mime_of_format(b"wav "));
    s29_pd("oa-none-none", &ai_speech::describe_openai(None, None));
    s29_pd("oa-wav-none", &ai_speech::describe_openai(Some(&b"wav"[..]), None));
    s29_pd("oa-pcm-none", &ai_speech::describe_openai(Some(&b"pcm"[..]), None));
    s29_pd("oa-wav-pcm", &ai_speech::describe_openai(Some(&b"wav"[..]), Some(&b"pcm"[..])));
    s29_pd("oa-pcm-wav", &ai_speech::describe_openai(Some(&b"pcm"[..]), Some(&b"wav"[..])));
    s29_pd("oa-none-empty", &ai_speech::describe_openai(None, Some(&b""[..])));
    s29_pd("oa-empty-none", &ai_speech::describe_openai(Some(&b""[..]), None));
    s29_pd("oa-PCM", &ai_speech::describe_openai(Some(&b"PCM"[..]), None));
    s29_pd("oa-unknown", &ai_speech::describe_openai(Some(&b"ogg"[..]), None));
    s29_pd("dg-e0-c0", &ai_speech::describe_deepgram(None, None, None));
    s29_pd("dg-e0-c1", &ai_speech::describe_deepgram(None, Some(&b"none"[..]), None));
    s29_pd("dg-e0-c2", &ai_speech::describe_deepgram(None, Some(&b"wav"[..]), None));
    s29_pd("dg-e0-c3", &ai_speech::describe_deepgram(None, Some(&b"WAV"[..]), None));
    s29_pd("dg-e0-c4", &ai_speech::describe_deepgram(None, Some(&b""[..]), None));
    s29_pd("dg-e0-c5", &ai_speech::describe_deepgram(None, Some(&b"ogg"[..]), None));
    s29_pd("dg-e1-c0", &ai_speech::describe_deepgram(Some(&b"linear16"[..]), None, None));
    s29_pd("dg-e1-c1", &ai_speech::describe_deepgram(Some(&b"linear16"[..]), Some(&b"none"[..]), None));
    s29_pd("dg-e1-c2", &ai_speech::describe_deepgram(Some(&b"linear16"[..]), Some(&b"wav"[..]), None));
    s29_pd("dg-e1-c3", &ai_speech::describe_deepgram(Some(&b"linear16"[..]), Some(&b"WAV"[..]), None));
    s29_pd("dg-e1-c4", &ai_speech::describe_deepgram(Some(&b"linear16"[..]), Some(&b""[..]), None));
    s29_pd("dg-e1-c5", &ai_speech::describe_deepgram(Some(&b"linear16"[..]), Some(&b"ogg"[..]), None));
    s29_pd("dg-e2-c0", &ai_speech::describe_deepgram(Some(&b"mulaw"[..]), None, None));
    s29_pd("dg-e2-c1", &ai_speech::describe_deepgram(Some(&b"mulaw"[..]), Some(&b"none"[..]), None));
    s29_pd("dg-e2-c2", &ai_speech::describe_deepgram(Some(&b"mulaw"[..]), Some(&b"wav"[..]), None));
    s29_pd("dg-e2-c3", &ai_speech::describe_deepgram(Some(&b"mulaw"[..]), Some(&b"WAV"[..]), None));
    s29_pd("dg-e2-c4", &ai_speech::describe_deepgram(Some(&b"mulaw"[..]), Some(&b""[..]), None));
    s29_pd("dg-e2-c5", &ai_speech::describe_deepgram(Some(&b"mulaw"[..]), Some(&b"ogg"[..]), None));
    s29_pd("dg-e3-c0", &ai_speech::describe_deepgram(Some(&b"alaw"[..]), None, None));
    s29_pd("dg-e3-c1", &ai_speech::describe_deepgram(Some(&b"alaw"[..]), Some(&b"none"[..]), None));
    s29_pd("dg-e3-c2", &ai_speech::describe_deepgram(Some(&b"alaw"[..]), Some(&b"wav"[..]), None));
    s29_pd("dg-e3-c3", &ai_speech::describe_deepgram(Some(&b"alaw"[..]), Some(&b"WAV"[..]), None));
    s29_pd("dg-e3-c4", &ai_speech::describe_deepgram(Some(&b"alaw"[..]), Some(&b""[..]), None));
    s29_pd("dg-e3-c5", &ai_speech::describe_deepgram(Some(&b"alaw"[..]), Some(&b"ogg"[..]), None));
    s29_pd("dg-e4-c0", &ai_speech::describe_deepgram(Some(&b"mp3"[..]), None, None));
    s29_pd("dg-e4-c1", &ai_speech::describe_deepgram(Some(&b"mp3"[..]), Some(&b"none"[..]), None));
    s29_pd("dg-e4-c2", &ai_speech::describe_deepgram(Some(&b"mp3"[..]), Some(&b"wav"[..]), None));
    s29_pd("dg-e4-c3", &ai_speech::describe_deepgram(Some(&b"mp3"[..]), Some(&b"WAV"[..]), None));
    s29_pd("dg-e4-c4", &ai_speech::describe_deepgram(Some(&b"mp3"[..]), Some(&b""[..]), None));
    s29_pd("dg-e4-c5", &ai_speech::describe_deepgram(Some(&b"mp3"[..]), Some(&b"ogg"[..]), None));
    s29_pd("dg-e5-c0", &ai_speech::describe_deepgram(Some(&b"wav"[..]), None, None));
    s29_pd("dg-e5-c1", &ai_speech::describe_deepgram(Some(&b"wav"[..]), Some(&b"none"[..]), None));
    s29_pd("dg-e5-c2", &ai_speech::describe_deepgram(Some(&b"wav"[..]), Some(&b"wav"[..]), None));
    s29_pd("dg-e5-c3", &ai_speech::describe_deepgram(Some(&b"wav"[..]), Some(&b"WAV"[..]), None));
    s29_pd("dg-e5-c4", &ai_speech::describe_deepgram(Some(&b"wav"[..]), Some(&b""[..]), None));
    s29_pd("dg-e5-c5", &ai_speech::describe_deepgram(Some(&b"wav"[..]), Some(&b"ogg"[..]), None));
    s29_pd("dg-e6-c0", &ai_speech::describe_deepgram(Some(&b""[..]), None, None));
    s29_pd("dg-e6-c1", &ai_speech::describe_deepgram(Some(&b""[..]), Some(&b"none"[..]), None));
    s29_pd("dg-e6-c2", &ai_speech::describe_deepgram(Some(&b""[..]), Some(&b"wav"[..]), None));
    s29_pd("dg-e6-c3", &ai_speech::describe_deepgram(Some(&b""[..]), Some(&b"WAV"[..]), None));
    s29_pd("dg-e6-c4", &ai_speech::describe_deepgram(Some(&b""[..]), Some(&b""[..]), None));
    s29_pd("dg-e6-c5", &ai_speech::describe_deepgram(Some(&b""[..]), Some(&b"ogg"[..]), None));
    s29_pd("dg-e7-c0", &ai_speech::describe_deepgram(Some(&b"LINEAR16"[..]), None, None));
    s29_pd("dg-e7-c1", &ai_speech::describe_deepgram(Some(&b"LINEAR16"[..]), Some(&b"none"[..]), None));
    s29_pd("dg-e7-c2", &ai_speech::describe_deepgram(Some(&b"LINEAR16"[..]), Some(&b"wav"[..]), None));
    s29_pd("dg-e7-c3", &ai_speech::describe_deepgram(Some(&b"LINEAR16"[..]), Some(&b"WAV"[..]), None));
    s29_pd("dg-e7-c4", &ai_speech::describe_deepgram(Some(&b"LINEAR16"[..]), Some(&b""[..]), None));
    s29_pd("dg-e7-c5", &ai_speech::describe_deepgram(Some(&b"LINEAR16"[..]), Some(&b"ogg"[..]), None));
    s29_pd("dg-e8-c0", &ai_speech::describe_deepgram(Some(&b"opus"[..]), None, None));
    s29_pd("dg-e8-c1", &ai_speech::describe_deepgram(Some(&b"opus"[..]), Some(&b"none"[..]), None));
    s29_pd("dg-e8-c2", &ai_speech::describe_deepgram(Some(&b"opus"[..]), Some(&b"wav"[..]), None));
    s29_pd("dg-e8-c3", &ai_speech::describe_deepgram(Some(&b"opus"[..]), Some(&b"WAV"[..]), None));
    s29_pd("dg-e8-c4", &ai_speech::describe_deepgram(Some(&b"opus"[..]), Some(&b""[..]), None));
    s29_pd("dg-e8-c5", &ai_speech::describe_deepgram(Some(&b"opus"[..]), Some(&b"ogg"[..]), None));
    s29_pd("dg-rate0", &ai_speech::describe_deepgram(Some(&b"linear16"[..]), Some(&b"none"[..]), Some(0)));
    s29_pd("dg-rate-neg", &ai_speech::describe_deepgram(Some(&b"mulaw"[..]), Some(&b"none"[..]), Some(-5)));
    s29_pd("dg-rate-ignored-wav", &ai_speech::describe_deepgram(Some(&b"linear16"[..]), Some(&b"wav"[..]), Some(12345)));
    s29_pd("dg-rate-ignored-mp3", &ai_speech::describe_deepgram(Some(&b"mp3"[..]), None, Some(12345)));
    s29_pd("x01-dg-container-none-space", &ai_speech::describe_deepgram(Some(&b"linear16"[..]), Some(&b"none "[..]), None));
    s29_pd("x02-dg-container-None", &ai_speech::describe_deepgram(Some(&b"linear16"[..]), Some(&b"None"[..]), None));
    s29_pio("srm00", ai_speech::sample_rate_of_mime(None));
    s29_pio("srm01", ai_speech::sample_rate_of_mime(Some(&b""[..])));
    s29_pio("srm02", ai_speech::sample_rate_of_mime(Some(&b"audio/L16;codec=pcm;rate=24000"[..])));
    s29_pio("srm03", ai_speech::sample_rate_of_mime(Some(&b"audio/L16;rate=8000"[..])));
    s29_pio("srm04", ai_speech::sample_rate_of_mime(Some(&b"RATE=16000"[..])));
    s29_pio("srm05", ai_speech::sample_rate_of_mime(Some(&b"Rate=11025"[..])));
    s29_pio("srm06", ai_speech::sample_rate_of_mime(Some(&b"xrate=123"[..])));
    s29_pio("srm07", ai_speech::sample_rate_of_mime(Some(&b"rate="[..])));
    s29_pio("srm08", ai_speech::sample_rate_of_mime(Some(&b"rate=;rate=16000"[..])));
    s29_pio("srm09", ai_speech::sample_rate_of_mime(Some(&b"rate=abc;rate=16000"[..])));
    s29_pio("srm10", ai_speech::sample_rate_of_mime(Some(&b"rate=-5"[..])));
    s29_pio("srm11", ai_speech::sample_rate_of_mime(Some(&b"rate= 5"[..])));
    s29_pio("srm12", ai_speech::sample_rate_of_mime(Some(&b"rate=+5"[..])));
    s29_pio("srm13", ai_speech::sample_rate_of_mime(Some(&b"rate=0016000x"[..])));
    s29_pio("srm14", ai_speech::sample_rate_of_mime(Some(&b"rate=16000.5"[..])));
    s29_pio("srm15", ai_speech::sample_rate_of_mime(Some(&b"rate=0"[..])));
    s29_pio("srm16", ai_speech::sample_rate_of_mime(Some(&b"rate=4611686018427387903"[..])));
    s29_pio("srm17", ai_speech::sample_rate_of_mime(Some(&b"rate=4611686018427387904"[..])));
    s29_pio("srm18", ai_speech::sample_rate_of_mime(Some(&b"rate=99999999999999999999999"[..])));
    s29_pio("srm19", ai_speech::sample_rate_of_mime(Some(&b"rate=00000000000000000000000001"[..])));
    s29_pio("srm20", ai_speech::sample_rate_of_mime(Some(&b"rat=5"[..])));
    s29_pio("srm21", ai_speech::sample_rate_of_mime(Some(&b"rate"[..])));
    s29_pio("srm22", ai_speech::sample_rate_of_mime(Some(&b"rate=5rate=6"[..])));
    s29_pio("srm23", ai_speech::sample_rate_of_mime(Some(&b"audio/wav; rate =8000"[..])));
    s29_pio("srm24", ai_speech::sample_rate_of_mime(Some(&b"\xffrate=42"[..])));
    s29_pio("srm25", ai_speech::sample_rate_of_mime(Some(&b"rate=5;rate="[..])));
    s29_pio("srm26", ai_speech::sample_rate_of_mime(Some(&b"rate==5"[..])));
    s29_pio("srm27", ai_speech::sample_rate_of_mime(Some(&b"raterate=7"[..])));
    s29_pd("gg00", &ai_speech::describe_google(None));
    s29_pd("gg01", &ai_speech::describe_google(Some(&b""[..])));
    s29_pd("gg02", &ai_speech::describe_google(Some(&b"audio/wav"[..])));
    s29_pd("gg03", &ai_speech::describe_google(Some(&b"AUDIO/WAV"[..])));
    s29_pd("gg04", &ai_speech::describe_google(Some(&b" audio/wav ; rate=8000"[..])));
    s29_pd("gg05", &ai_speech::describe_google(Some(&b"audio/wav;rate=0"[..])));
    s29_pd("gg06", &ai_speech::describe_google(Some(&b"audio/wav;rate="[..])));
    s29_pd("gg07", &ai_speech::describe_google(Some(&b"audio/wav;rate=99999999999999999"[..])));
    s29_pd("gg08", &ai_speech::describe_google(Some(&b"audio/L16;codec=pcm;rate=16000"[..])));
    s29_pd("gg09", &ai_speech::describe_google(Some(&b"Audio/PCM"[..])));
    s29_pd("gg10", &ai_speech::describe_google(Some(&b" audio/mpeg "[..])));
    s29_pd("gg11", &ai_speech::describe_google(Some(&b"\x0baudio/wav\x0b"[..])));
    s29_pd("gg12", &ai_speech::describe_google(Some(&b"\x0caudio/wav\x0c"[..])));
    s29_pd("gg13", &ai_speech::describe_google(Some(&b"audio/wavx"[..])));
    s29_pd("gg14", &ai_speech::describe_google(Some(&b";rate=4000"[..])));
    s29_pd("gg15", &ai_speech::describe_google(Some(&b"audio/wav;RATE=22050"[..])));
    s29_pd("gg16", &ai_speech::describe_google(Some(&b"text/plain;rate=1;rate=2"[..])));
    s29_pd("gg17", &ai_speech::describe_google(Some(&b"\xff\xfe"[..])));
    s29_pd("gg18", &ai_speech::describe_google(Some(&b"audio/wav;"[..])));
    s29_pd("gg19", &ai_speech::describe_google(Some(&b"audio/wav ;x"[..])));
    s29_pd("gg20", &ai_speech::describe_google(Some(&b";audio/wav"[..])));
    s29_p("prov-openai-speech", &ai_speech::provider_of_route(b"openai-speech"));
    s29_p("prov-google-speech", &ai_speech::provider_of_route(b"google-speech"));
    s29_p("prov-elevenlabs-speech", &ai_speech::provider_of_route(b"elevenlabs-speech"));
    s29_p("prov-cartesia-speech", &ai_speech::provider_of_route(b"cartesia-speech"));
    s29_p("prov-deepgram-speech", &ai_speech::provider_of_route(b"deepgram-speech"));
    s29_p("prov-xai-speech", &ai_speech::provider_of_route(b"xai-speech"));
    s29_p("prov-", &ai_speech::provider_of_route(b""));
    s29_p("prov-openai", &ai_speech::provider_of_route(b"openai"));
    s29_p("prov-OpenAI-speech", &ai_speech::provider_of_route(b"OpenAI-speech"));
    s29_p("prov-custom-route", &ai_speech::provider_of_route(b"custom-route"));
    s29_pb("gem00", ai_speech::is_gemini_38_tts(b""));
    s29_pb("gem38-00", ai_speech::is_gemini_38(b""));
    s29_pb("gem01", ai_speech::is_gemini_38_tts(b"gemini-3.8-"));
    s29_pb("gem38-01", ai_speech::is_gemini_38(b"gemini-3.8-"));
    s29_pb("gem02", ai_speech::is_gemini_38_tts(b"gemini-3.8-tts"));
    s29_pb("gem38-02", ai_speech::is_gemini_38(b"gemini-3.8-tts"));
    s29_pb("gem03", ai_speech::is_gemini_38_tts(b"gemini-3.8--tts"));
    s29_pb("gem38-03", ai_speech::is_gemini_38(b"gemini-3.8--tts"));
    s29_pb("gem04", ai_speech::is_gemini_38_tts(b"gemini-3.8-x-tts"));
    s29_pb("gem38-04", ai_speech::is_gemini_38(b"gemini-3.8-x-tts"));
    s29_pb("gem05", ai_speech::is_gemini_38_tts(b"gemini-3.8-x-tts-hd"));
    s29_pb("gem38-05", ai_speech::is_gemini_38(b"gemini-3.8-x-tts-hd"));
    s29_pb("gem06", ai_speech::is_gemini_38_tts(b"gemini-3.8-x-ttsfoo"));
    s29_pb("gem38-06", ai_speech::is_gemini_38(b"gemini-3.8-x-ttsfoo"));
    s29_pb("gem07", ai_speech::is_gemini_38_tts(b"gemini-3.8-x-ttsfoo-tts"));
    s29_pb("gem38-07", ai_speech::is_gemini_38(b"gemini-3.8-x-ttsfoo-tts"));
    s29_pb("gem08", ai_speech::is_gemini_38_tts(b"gemini-3.8-x-tt"));
    s29_pb("gem38-08", ai_speech::is_gemini_38(b"gemini-3.8-x-tt"));
    s29_pb("gem09", ai_speech::is_gemini_38_tts(b"gemini-3.8-x-tt-tts"));
    s29_pb("gem38-09", ai_speech::is_gemini_38(b"gemini-3.8-x-tt-tts"));
    s29_pb("gem10", ai_speech::is_gemini_38_tts(b"gemini-3.8-tts-tts"));
    s29_pb("gem38-10", ai_speech::is_gemini_38(b"gemini-3.8-tts-tts"));
    s29_pb("gem11", ai_speech::is_gemini_38_tts(b"gemini-3.80-x-tts"));
    s29_pb("gem38-11", ai_speech::is_gemini_38(b"gemini-3.80-x-tts"));
    s29_pb("gem12", ai_speech::is_gemini_38_tts(b"gemini-3.8"));
    s29_pb("gem38-12", ai_speech::is_gemini_38(b"gemini-3.8"));
    s29_pb("gem13", ai_speech::is_gemini_38_tts(b"GEMINI-3.8-x-tts"));
    s29_pb("gem38-13", ai_speech::is_gemini_38(b"GEMINI-3.8-x-tts"));
    s29_pb("gem14", ai_speech::is_gemini_38_tts(b"gemini-3.8-X-TTS"));
    s29_pb("gem38-14", ai_speech::is_gemini_38(b"gemini-3.8-X-TTS"));
    s29_pb("gem15", ai_speech::is_gemini_38_tts(b"xgemini-3.8-x-tts"));
    s29_pb("gem38-15", ai_speech::is_gemini_38(b"xgemini-3.8-x-tts"));
    s29_pb("gem16", ai_speech::is_gemini_38_tts(b"gemini-3.8--tts-"));
    s29_pb("gem38-16", ai_speech::is_gemini_38(b"gemini-3.8--tts-"));
    s29_pb("gem17", ai_speech::is_gemini_38_tts(b"gemini-3.8-a-b-c-tts"));
    s29_pb("gem38-17", ai_speech::is_gemini_38(b"gemini-3.8-a-b-c-tts"));
    s29_pb("gem18", ai_speech::is_gemini_38_tts(b"gemini-3.8-\xff-tts"));
    s29_pb("gem38-18", ai_speech::is_gemini_38(b"gemini-3.8-\xff-tts"));
    s29_pb("gem19", ai_speech::is_gemini_38_tts(b"gemini-3.8--tts-x"));
    s29_pb("gem38-19", ai_speech::is_gemini_38(b"gemini-3.8--tts-x"));
    s29_pb("gem20", ai_speech::is_gemini_38_tts(b"gemini-3.8- -tts"));
    s29_pb("gem38-20", ai_speech::is_gemini_38(b"gemini-3.8- -tts"));
    s29_pu("cu-base-openai-speech", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"openai-speech", b"m", None, false, None, None, false)));
    s29_pu("cu-base-google-speech", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"google-speech", b"m", None, false, None, None, false)));
    s29_pu("cu-base-elevenlabs-speech", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"elevenlabs-speech", b"m", None, false, None, None, false)));
    s29_pu("cu-base-cartesia-speech", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"cartesia-speech", b"m", None, false, None, None, false)));
    s29_pu("cu-base-deepgram-speech", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"deepgram-speech", b"m", None, false, None, None, false)));
    s29_pu("cu-base-xai-speech", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"xai-speech", b"m", None, false, None, None, false)));
    s29_pu("cu-base-unknown", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"unknown", b"m", None, false, None, None, false)));
    s29_pu("cu-base-", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"", b"m", None, false, None, None, false)));
    s29_pu("cu-oa-lang", &ai_speech::check_unsupported_full(&s29_query(None, Some(Some(b"en".to_vec())), None, false, b"openai-speech", b"m", Some(&b"ogg"[..]), true, Some(&b"i"[..]), Some(&b"v"[..]), true)));
    s29_pu("cu-oa-lang-allowed", &ai_speech::check_unsupported_full(&s29_query(None, Some(Some(b"en".to_vec())), None, true, b"openai-speech", b"m", Some(&b"ogg"[..]), true, None, None, false)));
    s29_pu("cu-oa-lang-explicit-none", &ai_speech::check_unsupported_full(&s29_query(None, Some(None), None, false, b"openai-speech", b"m", None, false, None, None, false)));
    s29_pu("cu-oa-lang-empty", &ai_speech::check_unsupported_full(&s29_query(None, Some(Some(b"".to_vec())), None, false, b"openai-speech", b"m", None, false, None, None, false)));
    s29_pu("x03-oa-allowed-format", &ai_speech::check_unsupported_full(&s29_query(None, Some(Some(b"en".to_vec())), None, true, b"openai-speech", b"m", Some(&b"ogg"[..]), false, None, None, false)));
    s29_pu("cu-oa-fmt-mp3", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"openai-speech", b"m", Some(&b"mp3"[..]), false, None, None, false)));
    s29_pu("cu-oa-fmt-opus", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"openai-speech", b"m", Some(&b"opus"[..]), false, None, None, false)));
    s29_pu("cu-oa-fmt-aac", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"openai-speech", b"m", Some(&b"aac"[..]), false, None, None, false)));
    s29_pu("cu-oa-fmt-flac", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"openai-speech", b"m", Some(&b"flac"[..]), false, None, None, false)));
    s29_pu("cu-oa-fmt-wav", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"openai-speech", b"m", Some(&b"wav"[..]), false, None, None, false)));
    s29_pu("cu-oa-fmt-pcm", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"openai-speech", b"m", Some(&b"pcm"[..]), false, None, None, false)));
    s29_pu("cu-oa-fmt-MP3", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"openai-speech", b"m", Some(&b"MP3"[..]), false, None, None, false)));
    s29_pu("cu-oa-fmt-", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"openai-speech", b"m", Some(&b""[..]), false, None, None, false)));
    s29_pu("cu-oa-fmt-ogg", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"openai-speech", b"m", Some(&b"ogg"[..]), false, None, None, false)));
    s29_pu("cu-gg-all", &ai_speech::check_unsupported_full(&s29_query(Some(Some(1.5)), None, None, false, b"google-speech", b"gemini-3.8-x-tts", Some(&b"pcm"[..]), true, Some(&b"i"[..]), None, false)));
    s29_pu("cu-gg-speed-nan", &ai_speech::check_unsupported_full(&s29_query(Some(Some(f64::NAN)), None, None, false, b"google-speech", b"m", None, true, None, None, false)));
    s29_pu("cu-gg-speed-explicit-none", &ai_speech::check_unsupported_full(&s29_query(Some(None), None, None, false, b"google-speech", b"m", None, false, None, None, false)));
    s29_pu("x04-gg-speed-zero", &ai_speech::check_unsupported_full(&s29_query(Some(Some(0.)), None, None, false, b"google-speech", b"m", None, false, None, None, false)));
    s29_pu("cu-gg-ts", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"google-speech", b"gemini-3.8-x-tts", Some(&b"pcm"[..]), true, None, None, false)));
    s29_pu("cu-gg-pcm-gem-nostream", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"google-speech", b"gemini-3.8-x-tts", Some(&b"pcm"[..]), false, None, None, false)));
    s29_pu("cu-gg-pcm-gem-stream", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"google-speech", b"gemini-3.8-x-tts", Some(&b"pcm"[..]), false, None, None, true)));
    s29_pu("cu-gg-pcm-other", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"google-speech", b"other", Some(&b"pcm"[..]), false, None, None, false)));
    s29_pu("cu-gg-wav", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"google-speech", b"m", Some(&b"wav"[..]), false, None, None, true)));
    s29_pu("cu-el-instr", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"elevenlabs-speech", b"m", Some(&b"wav"[..]), true, Some(&b""[..]), None, true)));
    s29_pu("cu-el-stream-wav", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"elevenlabs-speech", b"m", Some(&b"wav"[..]), false, None, None, true)));
    s29_pu("cu-el-nostream-wav", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"elevenlabs-speech", b"m", Some(&b"wav"[..]), true, None, None, false)));
    s29_pu("cu-el-stream-mp3", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"elevenlabs-speech", b"m", Some(&b"mp3"[..]), true, None, None, true)));
    s29_pu("x05-el-stream-none", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"elevenlabs-speech", b"m", None, false, None, None, true)));
    s29_pu("cu-ca-pcm-stream", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"cartesia-speech", b"m", Some(&b"pcm"[..]), false, None, None, true)));
    s29_pu("cu-ca-wav-stream", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"cartesia-speech", b"m", Some(&b"wav"[..]), false, None, None, true)));
    s29_pu("cu-ca-mp3-ts", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"cartesia-speech", b"m", Some(&b"mp3"[..]), true, None, None, false)));
    s29_pu("cu-ca-wav-plain", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"cartesia-speech", b"m", Some(&b"wav"[..]), false, None, None, false)));
    s29_pu("cu-ca-none-stream", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"cartesia-speech", b"m", None, false, None, None, true)));
    s29_pu("cu-ca-ogg-plain", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"cartesia-speech", b"m", Some(&b"ogg"[..]), false, None, None, false)));
    s29_pu("cu-ca-ogg-stream", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"cartesia-speech", b"m", Some(&b"ogg"[..]), true, None, None, true)));
    s29_pu("cu-ca-empty", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"cartesia-speech", b"m", Some(&b""[..]), false, None, None, false)));
    s29_pu("cu-ca-pcm-ts", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"cartesia-speech", b"m", Some(&b"pcm"[..]), true, None, None, false)));
    s29_pu("cu-ca-instr-first", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"cartesia-speech", b"m", Some(&b"ogg"[..]), true, Some(&b"i"[..]), None, true)));
    s29_pu("cu-dg-all", &ai_speech::check_unsupported_full(&s29_query(None, Some(Some(b"en".to_vec())), None, false, b"deepgram-speech", b"m", Some(&b"ogg"[..]), true, Some(&b"i"[..]), Some(&b"v"[..]), true)));
    s29_pu("cu-dg-lang", &ai_speech::check_unsupported_full(&s29_query(None, Some(Some(b"en".to_vec())), None, false, b"deepgram-speech", b"m", None, true, Some(&b"i"[..]), None, false)));
    s29_pu("cu-dg-instr", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"deepgram-speech", b"m", None, true, Some(&b"i"[..]), None, false)));
    s29_pu("cu-dg-ts", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"deepgram-speech", b"m", Some(&b"ogg"[..]), true, None, None, false)));
    s29_pu("x06-dg-voice-empty", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"deepgram-speech", b"m", None, false, None, Some(&b""[..]), false)));
    s29_pu("cu-xai-fmt-mp3", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"xai-speech", b"m", Some(&b"mp3"[..]), true, None, None, true)));
    s29_pu("cu-xai-fmt-wav", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"xai-speech", b"m", Some(&b"wav"[..]), true, None, None, true)));
    s29_pu("cu-xai-fmt-pcm", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"xai-speech", b"m", Some(&b"pcm"[..]), true, None, None, true)));
    s29_pu("cu-xai-fmt-mulaw", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"xai-speech", b"m", Some(&b"mulaw"[..]), true, None, None, true)));
    s29_pu("cu-xai-fmt-alaw", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"xai-speech", b"m", Some(&b"alaw"[..]), true, None, None, true)));
    s29_pu("cu-xai-fmt-opus", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"xai-speech", b"m", Some(&b"opus"[..]), true, None, None, true)));
    s29_pu("cu-xai-fmt-", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"xai-speech", b"m", Some(&b""[..]), true, None, None, true)));
    s29_pu("cu-xai-instr-first", &ai_speech::check_unsupported_full(&s29_query(None, None, None, false, b"xai-speech", b"m", Some(&b"opus"[..]), false, Some(&b"i"[..]), None, false)));
    s29_pu("cu-provider-override", &ai_speech::check_unsupported_full(&s29_query(None, None, Some(b"custom".to_vec()), false, b"openai-speech", b"m", None, true, None, None, false)));
    s29_pu("cu-provider-empty", &ai_speech::check_unsupported_full(&s29_query(None, None, Some(b"".to_vec()), false, b"openai-speech", b"m", None, true, None, None, false)));
    s29_pu("cu-unknown-all", &ai_speech::check_unsupported_full(&s29_query(Some(Some(1.)), Some(Some(b"en".to_vec())), None, false, b"mystery", b"gemini-3.8-x-tts", Some(&b"ogg"[..]), true, Some(&b"i"[..]), Some(&b"v"[..]), true)));
    s29_pu("cu-wrap-google-pcm-gem", &ai_speech::check_unsupported(b"google-speech", b"gemini-3.8-x-tts", Some(&b"pcm"[..]), false, None, None, false));
    s29_pu("cu-wrap-openai-ts", &ai_speech::check_unsupported(b"openai-speech", b"m", None, true, None, None, false));
    s29_pu("cu-wrap-deepgram-ts", &ai_speech::check_unsupported(b"deepgram-speech", b"m", None, true, None, None, false));
    s29_pu("x07-wrap-cartesia-wav-stream", &ai_speech::check_unsupported(b"cartesia-speech", b"m", Some(&b"wav"[..]), false, None, None, true));
    s29_pb("vs00", ai_speech::valid_speed(None));
    s29_pb("vs01", ai_speech::valid_speed(Some(1.)));
    s29_pb("vs02", ai_speech::valid_speed(Some(0.)));
    s29_pb("vs03", ai_speech::valid_speed(Some(-0.0)));
    s29_pb("vs04", ai_speech::valid_speed(Some(-1.0)));
    s29_pb("vs05", ai_speech::valid_speed(Some(f64::NAN)));
    s29_pb("vs06", ai_speech::valid_speed(Some(f64::INFINITY)));
    s29_pb("vs07", ai_speech::valid_speed(Some(f64::NEG_INFINITY)));
    s29_pb("vs08", ai_speech::valid_speed(Some(1e-320)));
    s29_pb("vs09", ai_speech::valid_speed(Some(4.9e-324)));
    s29_pfo("puh00", ai_speech::parse_usage_header(None));
    s29_pfo("puh01", ai_speech::parse_usage_header(Some(&b""[..])));
    s29_pfo("puh02", ai_speech::parse_usage_header(Some(&b" "[..])));
    s29_pfo("puh03", ai_speech::parse_usage_header(Some(&b"\x09\x0a\x0d\x0c"[..])));
    s29_pfo("puh04", ai_speech::parse_usage_header(Some(&b"5"[..])));
    s29_pfo("puh05", ai_speech::parse_usage_header(Some(&b" 5 "[..])));
    s29_pfo("puh06", ai_speech::parse_usage_header(Some(&b"+5"[..])));
    s29_pfo("puh07", ai_speech::parse_usage_header(Some(&b"-5"[..])));
    s29_pfo("puh08", ai_speech::parse_usage_header(Some(&b"-0"[..])));
    s29_pfo("puh09", ai_speech::parse_usage_header(Some(&b"0"[..])));
    s29_pfo("puh10", ai_speech::parse_usage_header(Some(&b".5"[..])));
    s29_pfo("puh11", ai_speech::parse_usage_header(Some(&b"5."[..])));
    s29_pfo("puh12", ai_speech::parse_usage_header(Some(&b"1e3"[..])));
    s29_pfo("puh13", ai_speech::parse_usage_header(Some(&b"1E-3"[..])));
    s29_pfo("puh14", ai_speech::parse_usage_header(Some(&b"0x1p4"[..])));
    s29_pfo("puh15", ai_speech::parse_usage_header(Some(&b"0x10"[..])));
    s29_pfo("puh16", ai_speech::parse_usage_header(Some(&b"1_000"[..])));
    s29_pfo("puh17", ai_speech::parse_usage_header(Some(&b"_1"[..])));
    s29_pfo("puh18", ai_speech::parse_usage_header(Some(&b"1_"[..])));
    s29_pfo("puh19", ai_speech::parse_usage_header(Some(&b"inf"[..])));
    s29_pfo("puh20", ai_speech::parse_usage_header(Some(&b"Infinity"[..])));
    s29_pfo("puh21", ai_speech::parse_usage_header(Some(&b"-inf"[..])));
    s29_pfo("puh22", ai_speech::parse_usage_header(Some(&b"nan"[..])));
    s29_pfo("puh23", ai_speech::parse_usage_header(Some(&b"nan(123)"[..])));
    s29_pfo("puh24", ai_speech::parse_usage_header(Some(&b"5 5"[..])));
    s29_pfo("puh25", ai_speech::parse_usage_header(Some(&b"5x"[..])));
    s29_pfo("puh26", ai_speech::parse_usage_header(Some(&b"x5"[..])));
    s29_pfo("puh27", ai_speech::parse_usage_header(Some(&b"\x0b5"[..])));
    s29_pfo("puh28", ai_speech::parse_usage_header(Some(&b"\x0b 5"[..])));
    s29_pfo("puh29", ai_speech::parse_usage_header(Some(&b"5\x0b"[..])));
    s29_pfo("puh30", ai_speech::parse_usage_header(Some(&b"1e999"[..])));
    s29_pfo("puh31", ai_speech::parse_usage_header(Some(&b"1e-999"[..])));
    s29_pfo("puh32", ai_speech::parse_usage_header(Some(&b"-1e-999"[..])));
    s29_pfo("puh33", ai_speech::parse_usage_header(Some(&b"0.1"[..])));
    s29_pfo("puh34", ai_speech::parse_usage_header(Some(&b"  +0x1.8p1  "[..])));
    s29_pfo("puh35", ai_speech::parse_usage_header(Some(&b"5\x0a5"[..])));
    s29_pfo("puh36", ai_speech::parse_usage_header(Some(&b"."[..])));
    s29_pfo("puh37", ai_speech::parse_usage_header(Some(&b"+"[..])));
    s29_pfo("puh38", ai_speech::parse_usage_header(Some(&b"e5"[..])));
    s29_pfo("puh39", ai_speech::parse_usage_header(Some(&b"1e"[..])));
    s29_pfo("puh40", ai_speech::parse_usage_header(Some(&b"1e+"[..])));
    s29_pfo("puh41", ai_speech::parse_usage_header(Some(&b"0b101"[..])));
    s29_pfo("puh42", ai_speech::parse_usage_header(Some(&b"0o17"[..])));
    s29_pfo("puh43", ai_speech::parse_usage_header(Some(&b"1_000.5"[..])));
    s29_pfo("puh44", ai_speech::parse_usage_header(Some(&b"0x1p-2"[..])));
    s29_pfo("puh45", ai_speech::parse_usage_header(Some(&b"5e-324"[..])));
    s29_pfo("puh46", ai_speech::parse_usage_header(Some(&b"2.5e-324"[..])));
    s29_pfo("puh47", ai_speech::parse_usage_header(Some(&b"0x1.fffffffffffffp1023"[..])));
    s29_pfo("puh48", ai_speech::parse_usage_header(Some(&b"9007199254740993"[..])));
    s29_pfo("puh49", ai_speech::parse_usage_header(Some(&b"1e308"[..])));
    s29_pfo("puh50", ai_speech::parse_usage_header(Some(&b"1.7976931348623157e308"[..])));
    s29_pe("cof00", &ai_speech::classify_openai_frame(b""));
    s29_pe("cof01", &ai_speech::classify_openai_frame(b"not json"));
    s29_pe("cof02", &ai_speech::classify_openai_frame(b"{"));
    s29_pe("cof03", &ai_speech::classify_openai_frame(b"null"));
    s29_pe("cof04", &ai_speech::classify_openai_frame(b"[]"));
    s29_pe("cof05", &ai_speech::classify_openai_frame(b"123"));
    s29_pe("cof06", &ai_speech::classify_openai_frame(b"\"x\""));
    s29_pe("cof07", &ai_speech::classify_openai_frame(b"{}"));
    s29_pe("cof08", &ai_speech::classify_openai_frame(b"{\"type\":\"speech.audio.delta\",\"audio\":\"aGVsbG8=\"}"));
    s29_pe("cof09", &ai_speech::classify_openai_frame(b"{\"type\":\"speech.audio.delta\",\"audio\":\"\"}"));
    s29_pe("cof10", &ai_speech::classify_openai_frame(b"{\"type\":\"speech.audio.delta\",\"audio\":\"===\"}"));
    s29_pe("cof11", &ai_speech::classify_openai_frame(b"{\"type\":\"speech.audio.delta\",\"audio\":\"a-b_c\"}"));
    s29_pe("cof12", &ai_speech::classify_openai_frame(b"{\"type\":\"speech.audio.delta\",\"audio\":\"a b\"}"));
    s29_pe("cof13", &ai_speech::classify_openai_frame(b"{\"type\":\"speech.audio.delta\",\"audio\":\"a\\nb\"}"));
    s29_pe("cof14", &ai_speech::classify_openai_frame(b"{\"type\":\"speech.audio.delta\"}"));
    s29_pe("cof15", &ai_speech::classify_openai_frame(b"{\"type\":\"speech.audio.delta\",\"audio\":123}"));
    s29_pe("cof16", &ai_speech::classify_openai_frame(b"{\"type\":\"speech.audio.delta\",\"audio\":null}"));
    s29_pe("cof17", &ai_speech::classify_openai_frame(b"{\"type\":\"speech.audio.done\"}"));
    s29_pe("cof18", &ai_speech::classify_openai_frame(b"{\"type\":123,\"audio\":\"!!!\"}"));
    s29_pe("cof19", &ai_speech::classify_openai_frame(b"{\"audio\":\"!!!\"}"));
    s29_pe("cof20", &ai_speech::classify_openai_frame(b"{\"type\":\"speech.audio.delta\",\"type\":\"other\",\"audio\":\"!!!\"}"));
    s29_pe("cof21", &ai_speech::classify_openai_frame(b"{\"type\":\"other\",\"type\":\"speech.audio.delta\",\"audio\":\"!!!\"}"));
    s29_pe("cof22", &ai_speech::classify_openai_frame(b"{/*c*/\"type\":\"speech.audio.delta\",\"audio\":\"QUJD\",}"));
    s29_pe("cof23", &ai_speech::classify_openai_frame(b"\xef\xbb\xbf{\"type\":\"speech.audio.delta\",\"audio\":\"QUJD\"}"));
    s29_pe("cof24", &ai_speech::classify_openai_frame(b"{\"type\":\"speech.audio.delta\",\"audio\":\"\xc3\xa9\"}"));
    s29_pe("cof25", &ai_speech::classify_openai_frame(b"{\"type\":\"speech.audio.delta\",\"audio\":\"+/\"}"));
    s29_pe("cof26", &ai_speech::classify_openai_frame(b"{\"type\":\"speech.audio.delta\",\"audio\":\"QUJDRA\"}"));
    s29_pe("ccf00", &ai_speech::classify_cartesia_frame(b""));
    s29_pe("ccf01", &ai_speech::classify_cartesia_frame(b"not json"));
    s29_pe("ccf02", &ai_speech::classify_cartesia_frame(b"null"));
    s29_pe("ccf03", &ai_speech::classify_cartesia_frame(b"[]"));
    s29_pe("ccf04", &ai_speech::classify_cartesia_frame(b"{}"));
    s29_pe("ccf05", &ai_speech::classify_cartesia_frame(b"{\"type\":\"error\",\"title\":\"T\",\"message\":\"M\"}"));
    s29_pe("ccf06", &ai_speech::classify_cartesia_frame(b"{\"type\":\"error\"}"));
    s29_pe("ccf07", &ai_speech::classify_cartesia_frame(b"{\"type\":\"error\",\"title\":1,\"message\":null}"));
    s29_pe("ccf08", &ai_speech::classify_cartesia_frame(b"{\"type\":\"error\",\"title\":\"\",\"message\":\"\"}"));
    s29_pe("ccf09", &ai_speech::classify_cartesia_frame(b"{\"type\":\"Error\",\"title\":\"T\"}"));
    s29_pe("ccf10", &ai_speech::classify_cartesia_frame(b"{\"type\":\"data\",\"title\":\"T\"}"));
    s29_pe("ccf11", &ai_speech::classify_cartesia_frame(b"{\"type\":\"error\",\"title\":\"a\",\"title\":\"b\",\"message\":\"m\"}"));
    s29_pe("ccf12", &ai_speech::classify_cartesia_frame(b"{\"type\":\"error\",\"message\":\"\xff\"}"));
    s29_pe("ccf13", &ai_speech::classify_cartesia_frame(b"{\"type\":\"error\",\"title\":\"%s %d\",\"message\":\"100%\"}"));
    s29_pe("cgb00", &ai_speech::classify_google_body(b""));
    s29_pe("cgb01", &ai_speech::classify_google_body(b"not json"));
    s29_pe("cgb02", &ai_speech::classify_google_body(b"null"));
    s29_pe("cgb03", &ai_speech::classify_google_body(b"{}"));
    s29_pe("cgb04", &ai_speech::classify_google_body(b"{\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}"));
    s29_pe("cgb05", &ai_speech::classify_google_body(b"{\"promptFeedback\":{\"blockReason\":null}}"));
    s29_pe("cgb06", &ai_speech::classify_google_body(b"{\"promptFeedback\":{\"blockReason\":0}}"));
    s29_pe("cgb07", &ai_speech::classify_google_body(b"{\"promptFeedback\":{}}"));
    s29_pe("cgb08", &ai_speech::classify_google_body(b"{\"promptFeedback\":\"blockReason\"}"));
    s29_pe("cgb09", &ai_speech::classify_google_body(b"{\"promptFeedback\":[{\"blockReason\":1}]}"));
    s29_pe("cgb10", &ai_speech::classify_google_body(b"{\"promptFeedback\":null}"));
    s29_pe("cgb11", &ai_speech::classify_google_body(b"{\"candidates\":[]}"));
    s29_pe("cgb12", &ai_speech::classify_google_body(b"{\"promptFeedback\":{\"blockReason\":\"X\"},\"promptFeedback\":{}}"));
    s29_pe("cgb13", &ai_speech::classify_google_body(b"{\"promptFeedback\":{\"blockReason\":false}}"));
    s29_pr("prec00", &ai_speech::parse_record(b""));
    s29_pr("prec01", &ai_speech::parse_record(b"not json"));
    s29_pr("prec02", &ai_speech::parse_record(b"null"));
    s29_pr("prec03", &ai_speech::parse_record(b"[]"));
    s29_pr("prec04", &ai_speech::parse_record(b"123"));
    s29_pr("prec05", &ai_speech::parse_record(b"\"x\""));
    s29_pr("prec06", &ai_speech::parse_record(b"{}"));
    s29_pr("prec07", &ai_speech::parse_record(b"{\"audio_base64\":\"QUJD\"}"));
    s29_pr("prec08", &ai_speech::parse_record(b"{\"audio_base64\":123}"));
    s29_pr("prec09", &ai_speech::parse_record(b"{\"audio_base64\":\"QQ==\",\"alignment\":{\"characters\":[\"a\",\"b\"],\"character_start_times_seconds\":[0,0.5],\"character_end_times_seconds\":[0.5,1]}}"));
    s29_pr("prec10", &ai_speech::parse_record(b"{\"alignment\":{\"characters\":[\"a\",1,\"b\",null,\"c\"],\"character_start_times_seconds\":[0,\"x\",2],\"character_end_times_seconds\":[1]}}"));
    s29_pr("prec11", &ai_speech::parse_record(b"{\"alignment\":{\"characters\":[\"a\"],\"character_start_times_seconds\":[1e999,-0],\"character_end_times_seconds\":[-0.0]}}"));
    s29_pr("prec12", &ai_speech::parse_record(b"{\"alignment\":\"nope\"}"));
    s29_pr("prec13", &ai_speech::parse_record(b"{\"alignment\":null}"));
    s29_pr("prec14", &ai_speech::parse_record(b"{\"alignment\":{\"characters\":\"ab\"}}"));
    s29_pr("prec15", &ai_speech::parse_record(b"{\"alignment\":{\"characters\":[],\"character_start_times_seconds\":[1]}}"));
    s29_pr("prec16", &ai_speech::parse_record(b"{\"audio_base64\":\"a\",\"audio_base64\":\"b\"}"));
    s29_pr("prec17", &ai_speech::parse_record(b"{\"alignment\":{\"characters\":[\"\\u00e9\",\"\\ud83d\\ude00\"]}}"));
    s29_pr("prec18", &ai_speech::parse_record(b"{\"alignment\":{\"characters\":[[\"a\"],\"b\"],\"character_start_times_seconds\":[true,2],\"character_end_times_seconds\":[3,4,5]}}"));
    s29_pr("prec19", &ai_speech::parse_record(b"{\"alignment\":{\"characters\":[\"a\",\"b\"],\"character_start_times_seconds\":\"nope\"}}"));
    s29_show_chunks("ch-empty", &vec![]);
    s29_show_chunks("ch-one", &vec![b"{\"audio_base64\":\"QQ==\"}\x0a".to_vec()]);
    s29_show_chunks("ch-no-newline", &vec![b"{\"audio_base64\":\"QQ==\"}".to_vec()]);
    s29_show_chunks("ch-split", &vec![b"{\"audio_base64\":".to_vec(), b"\"QQ==\"}\x0a{\"audio_".to_vec(), b"base64\":\"Qg==\"}\x0a".to_vec()]);
    s29_show_chunks("ch-multi", &vec![b"{\"audio_base64\":\"QQ==\"}\x0a{\"audio_base64\":\"Qg==\"}\x0a".to_vec()]);
    s29_show_chunks("ch-blank-lines", &vec![b"\x0a  \x0a\x09\x0a{\"audio_base64\":\"QQ==\"}\x0a\x0a".to_vec()]);
    s29_show_chunks("ch-crlf", &vec![b"{\"audio_base64\":\"QQ==\"}\x0d\x0a".to_vec()]);
    s29_show_chunks("ch-spaces", &vec![b"  {\"audio_base64\":\"QQ==\"}  \x0a".to_vec()]);
    s29_show_chunks("ch-vt", &vec![b"\x0b{\"audio_base64\":\"QQ==\"}\x0a".to_vec()]);
    s29_show_chunks("ch-bad-then-good", &vec![b"not json\x0a{\"audio_base64\":\"QQ==\"}\x0a{\"bad\"\x0a{\"audio_base64\":\"Qg==\"}\x0a".to_vec()]);
    s29_show_chunks("ch-nonobject", &vec![b"null\x0a123\x0a".to_vec()]);
    s29_show_chunks("ch-trailing-partial", &vec![b"{\"audio_base64\":\"QQ==\"}\x0a{\"audio_base64\":\"Qg==\"}".to_vec()]);
    s29_show_chunks("ch-empty-chunks", &vec![b"".to_vec(), b"".to_vec(), b"{\"audio_base64\":\"QQ==\"}\x0a".to_vec(), b"".to_vec()]);
    s29_show_chunks("x08-ch-cr-split", &vec![b"{\"audio_base64\":\"QQ==\"}\x0d".to_vec(), b"\x0a".to_vec()]);
    s29_show_chunks("x09-ch-ff-line", &vec![b"{\"audio_base64\":\"QQ==\"}\x0c\x0a".to_vec()]);
    s29_show_chunks("x10-ch-blank-between", &vec![b"{\"audio_base64\":\"QQ==\"}\x0a\x0a\x0a{\"audio_base64\":\"Qg==\"}\x0a".to_vec()]);
    s29_p("events-empty", &s29_join(&ai_speech::event_types_of_records(&[]), b","));
}
