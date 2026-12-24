(* cxu gateway enforcement: fallback routing, structured
   usage pricing (modelRates), auto-ban, disabled/quota
   gates, advanced-mapping target gates, single-mode
   failover, in-memory polling cursor, free-channel delayed
   retry, redirects, 204 framing, /models shape, method and
   /v2 routing, header/query leak guards, one log line per
   request, keys commands, health auth, Responses
   namespace-tool flatten/restore, and the command
   blacklist policy table. Local 127.0.0.1 mock only. *)

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let run_capture command =
  let channel = Unix.open_process_in command in
  let buffer = Buffer.create 4096 in
  (try
     while true do
       Buffer.add_channel buffer channel 4096
     done
   with End_of_file -> ());
  ignore (Unix.close_process_in channel);
  Buffer.contents buffer

let write_file path text =
  let oc = open_out_bin path in
  output_string oc text;
  close_out oc

let read_file path =
  let ic = open_in_bin path in
  let buffer = Buffer.create 4096 in
  (try
     while true do
       Buffer.add_channel buffer ic 4096
     done
   with End_of_file -> ());
  close_in ic;
  Buffer.contents buffer

let () =
  let repo =
    let rec go dir depth =
      if
        Sys.file_exists (Filename.concat dir "lib/plugin_sdk.ml")
        && Sys.file_exists (Filename.concat dir "dune-project")
      then dir
      else if depth <= 0 then failwith "repo root not found"
      else go (Filename.dirname dir) (depth - 1)
    in
    go (Sys.getcwd ()) 6
  in
  let plugin = Filename.concat repo "plugins/cxu" in
  ignore
    (run_capture
       ("cd " ^ Filename.quote plugin ^ " && ./build.sh"));
  let cxu = Filename.concat plugin "cxu" in
  check "cxu built" (Sys.file_exists cxu);
  let home = Filename.temp_file "cxu-gateway-home" "" in
  Sys.remove home;
  Unix.mkdir home 0o755;
  let config = Filename.concat home ".config/opencode" in
  ignore (run_capture ("mkdir -p " ^ Filename.quote config));
  let base_port = 20000 + (Unix.getpid () mod 20000) in
  let upstream_port = base_port in
  let gateway_port = base_port + 1 in
  let counter = Filename.concat home "flaky-count" in
  write_file counter "0";
  let mock = Filename.concat home "mock.py" in
  write_file mock
    (Printf.sprintf
       {|import http.server,json
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def reply(self,code,body,extra=None):
        self.send_response(code)
        self.send_header('Content-Type','application/json')
        if extra:
            for k,v in extra.items(): self.send_header(k,v)
        self.send_header('Content-Length',str(len(body)))
        self.end_headers()
        if self.command!='HEAD': self.wfile.write(body)
    def do_GET(self): self.handle_req()
    def do_POST(self): self.handle_req()
    def handle_req(self):
        raw=self.rfile.read(int(self.headers.get('Content-Length') or 0))
        usage=b'{"id":"x","choices":[],"usage":{"prompt_tokens":250000,"completion_tokens":250000}}'
        if self.path.startswith('/bad'):
            self.reply(500,b'{"error":"boom"}')
        elif self.path.startswith('/auth'):
            self.reply(401,b'{"error":"bad key"}')
        elif self.path.startswith('/errusage'):
            self.reply(500,b'{"error":"x","usage":{"prompt_tokens":999999,"completion_tokens":999999}}')
        elif self.path.startswith('/keyfail'):
            if 'sk-bad' in (self.headers.get('Authorization') or ''):
                self.reply(401,b'{"error":"bad key"}')
            else: self.reply(200,usage)
        elif self.path.startswith('/flaky'):
            n=int(open(%S).read())+1
            open(%S,'w').write(str(n))
            if n<2: self.reply(429,b'{"error":"slow down"}')
            else: self.reply(200,usage)
        elif self.path.startswith('/redir'):
            self.reply(307,b'',{'Location':'/good/v1/chat/completions'})
        elif self.path.startswith('/nocontent'):
            self.send_response(204); self.send_header('Content-Length','0'); self.end_headers()
        elif self.path.startswith('/pairing'):
            req=json.loads(raw or b'{}')
            order=','.join((it.get('type') or it.get('role') or '?')+':'+(it.get('call_id') or '') for it in req.get('input') or [])
            outs=','.join(str(it.get('output')) for it in req.get('input') or [] if 'output' in it)
            body=json.dumps({'order':order,'outs':outs}).encode()
            self.reply(200,body)
        elif self.path.startswith('/customjson'):
            body=json.dumps({'id':'r1','output':[{'type':'custom_tool_call','call_id':'x1','name':'patch','input':'{"input": "diff-body"}'},{'type':'custom_tool_call','call_id':'x2','name':'patch','input':'{"input": "keep", "extra": 1}'},{'type':'custom_tool_call','call_id':'x3','name':'patch','input':'plain free form'}],'usage':{'input_tokens':10,'output_tokens':5}}).encode()
            self.reply(200,body)
        elif self.path.startswith('/customsse'):
            ev1=json.dumps({'type':'response.custom_tool_call_input.done','item_id':'x1','input':'{"input": "sse-diff"}'})
            ev2=json.dumps({'type':'response.output_item.done','item':{'type':'custom_tool_call','call_id':'x1','name':'patch','input':'{"input": "sse-diff"}'}})
            body=('data: '+ev1+'\n\ndata: '+ev2+'\n\ndata: [DONE]\n\n').encode()
            self.send_response(200)
            self.send_header('Content-Type','text/event-stream')
            self.send_header('Content-Length',str(len(body)))
            self.end_headers()
            for i in range(0,len(body),7):
                self.wfile.write(body[i:i+7]); self.wfile.flush()
        elif self.path.startswith('/nsfwd'):
            req=json.loads(raw or b'{}')
            def tname(t):
                if not isinstance(t,dict): return repr(t)
                f=t.get('function') if isinstance(t.get('function'),dict) else {}
                return t.get('name') or f.get('name') or t.get('type') or '?'
            def isum(it):
                if not isinstance(it,dict): return repr(it)
                if it.get('type')=='additional_tools':
                    return 'additional_tools['+'|'.join(tname(t) for t in it.get('tools') or [])+']'
                return str(it.get('type') or it.get('role') or '?')+':'+str(it.get('name') or '')+':'+str(it.get('namespace') or '-')
            tools='|'.join(tname(t) for t in req.get('tools') or [])
            inp='|'.join(isum(it) for it in req.get('input') or []) if isinstance(req.get('input'),list) else str(req.get('input'))
            ch=req.get('tool_choice')
            if isinstance(ch,dict):
                f=ch.get('function') if isinstance(ch.get('function'),dict) else {}
                choice=str(ch.get('name') or f.get('name') or '')+':'+str(ch.get('namespace') or '-')
            else: choice=str(ch)
            self.reply(200,json.dumps({'tools':tools,'input':inp,'choice':choice}).encode())
        elif self.path.startswith('/nsraw'):
            self.reply(200,raw)
        elif self.path.startswith('/nsjson'):
            body=json.dumps({'id':'r2','output':[{'type':'function_call','call_id':'a1','name':'alpha__read','arguments':'{}'},{'type':'function_call','call_id':'g1','name':'search','arguments':'{}'},{'type':'function_call','call_id':'p1','name':'calc','arguments':'{}'},{'type':'function_call','call_id':'s1','name':'read','arguments':'{}'},{'type':'function_call','call_id':'v1','name':'sa_vm_run','arguments':'{}'},{'type':'custom_tool_call','call_id':'b1','name':'beta__read','input':'{"input": "diff-body"}'},{'type':'function_call','call_id':'k1','name':'beta__read','namespace':'preset','arguments':'{}'},{'type':'function_call','call_id':'c9','name':'alpha__read__2','arguments':'{}'}],'usage':{'input_tokens':10,'output_tokens':5}},separators=(',',':')).encode()
            self.reply(200,body)
        elif self.path.startswith('/nssse'):
            ev1=json.dumps({'type':'response.output_item.done','item':{'type':'function_call','call_id':'a1','name':'alpha__read','arguments':'{}'}},separators=(',',':'))
            ev2=json.dumps({'type':'response.completed','response':{'output':[{'type':'custom_tool_call','call_id':'b1','name':'beta__read','input':'{"input": "sse-diff"}'}]}},separators=(',',':'))
            body=('data: '+ev1+'\n\ndata: '+ev2+'\n\ndata: [DONE]\n\n').encode()
            self.send_response(200)
            self.send_header('Content-Type','text/event-stream')
            self.send_header('Content-Length',str(len(body)))
            self.end_headers()
            for i in range(0,len(body),7):
                self.wfile.write(body[i:i+7]); self.wfile.flush()
        elif self.path.startswith('/nserr'):
            self.reply(500,b'{"type":"function_call","name":"alpha__read","error":"boom"}')
        elif self.path.startswith('/truncsse'):
            ev=json.dumps({'type':'response.function_call_arguments.delta','item_id':'f1','output_index':0,'delta':'{"path": "x'})
            body=('data: '+ev+'\n\n').encode()
            self.send_response(200); self.send_header('Content-Type','text/event-stream'); self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body)
        elif self.path.startswith('/finsse'):
            ev1=json.dumps({'type':'response.function_call_arguments.delta','item_id':'f1','output_index':0,'delta':'{}'})
            ev2=json.dumps({'type':'response.function_call_arguments.done','item_id':'f1','output_index':0,'arguments':'{}'})
            ev3=json.dumps({'type':'response.completed','response':{'output':[]}})
            body=('data: '+ev1+'\n\ndata: '+ev2+'\n\ndata: '+ev3+'\n\n').encode()
            self.send_response(200); self.send_header('Content-Type','text/event-stream'); self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body)
        elif self.path.startswith('/truncchat'):
            ev=json.dumps({'choices':[{'index':0,'delta':{'tool_calls':[{'index':0,'function':{'arguments':'{"path":'}}]},'finish_reason':None}]})
            body=('data: '+ev+'\n\n').encode()
            self.send_response(200); self.send_header('Content-Type','text/event-stream'); self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body)
        elif self.path.startswith('/truncant'):
            ev1=json.dumps({'type':'content_block_start','index':1,'content_block':{'type':'tool_use','id':'t1','name':'edit'}})
            ev2=json.dumps({'type':'content_block_delta','index':1,'delta':{'type':'input_json_delta','partial_json':'{"path":'}})
            body=('event: content_block_start\ndata: '+ev1+'\n\nevent: content_block_delta\ndata: '+ev2+'\n\n').encode()
            self.send_response(200); self.send_header('Content-Type','text/event-stream'); self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body)
        elif self.path.startswith('/echo'):
            body=json.dumps({'path':self.path,'cookie':self.headers.get('Cookie'),'auth':self.headers.get('Authorization')}).encode()
            self.reply(200,body)
        elif self.path.startswith('/gemchat'):
            req=json.loads(raw or b'{}')
            prompt=req['messages'][0]['content'][0]['text']
            url='https://img.example'+self.path+'?prompt='+prompt+'&modalities='+','.join(req.get('modalities') or [])+'&auth='+('1' if self.headers.get('Authorization')=='Bearer sk-gem' else '0')
            body=json.dumps({'choices':[{'message':{'content':[{'type':'image_url','image_url':{'url':url}},{'type':'text','text':'see '+url}]}}]}).encode()
            self.reply(200,body)
        elif self.path.startswith('/gemnative'):
            req=json.loads(raw or b'{}')
            prompt=req['contents'][0]['parts'][0]['text']
            uri='https://img.example'+self.path+'?prompt='+prompt+'&mods='+','.join(req['generationConfig']['responseModalities'])+'&goog='+('1' if self.headers.get('X-Goog-Api-Key')=='sk-native' else '0')
            body=json.dumps({'candidates':[{'content':{'parts':[{'inlineData':{'data':'aGVsbG8=','mimeType':'image/png'}},{'fileData':{'fileUri':uri}}]}}]}).encode()
            self.reply(200,body)
        elif self.path.startswith('/asyncvid'):
            if self.command=='POST':
                req=json.loads(raw or b'{}')
                if req.get('prompt')=='notask':
                    self.reply(200,b'{"status":"queued"}')
                elif req.get('prompt')=='failtask':
                    self.reply(200,b'{"task_id":"fail1"}')
                else:
                    info={'size':req.get('size'),'n':req.get('n'),'fmt':req.get('response_format'),'model':req.get('model'),'auth':'1' if self.headers.get('Authorization')=='Bearer sk-async' else '0','path':self.path}
                    open(%S,'w').write(json.dumps(info))
                    self.reply(200,b'{"task_id":"task1"}')
            elif self.path.endswith('/videos/fail1'):
                self.reply(200,b'{"status":"failed","error":{"message":"async boom"}}')
            elif self.path.endswith('/videos/task1'):
                try: n=int(open(%S).read())
                except Exception: n=0
                open(%S,'w').write(str(n+1))
                if n<1:
                    self.reply(200,b'{"status":"processing"}')
                else:
                    info=json.load(open(%S))
                    url='https://img.example'+info['path']+'?size='+str(info['size'])+'&n='+str(info['n'])+'&fmt='+str(info['fmt'])+'&model='+str(info['model'])+'&auth='+info['auth']
                    body=json.dumps({'status':'completed','created_at':123,'url':url,'result':{'images':[url]}}).encode()
                    self.reply(200,body)
            else:
                self.reply(404,b'{"error":"no task"}')
        else:
            self.reply(200,usage)
http.server.HTTPServer(('127.0.0.1',%d),H).serve_forever()
|}
       counter counter (counter ^ "-async")
       (counter ^ "-poll") (counter ^ "-poll")
       (counter ^ "-async") upstream_port);
  let group id base extra =
    Printf.sprintf
      {|{"id":"%s","name":"%s","kind":"text","status":"enabled","baseUrl":"http://127.0.0.1:%d%s","groupRatio":2,"quotaUsd":null,"usedQuotaUsd":0,"priority":0,"weight":1,"keyMode":"single","models":["m1"],"responseProtocol":"openai","authType":"bearer","credentialMode":"group","keys":["sk-test"],"commandBlacklistEnabled":true,"commandBlacklist":["dropme"],"networkAllowlist":["*.example.com"]%s}|}
      id id upstream_port base extra
  in
  let store =
    Printf.sprintf
      {|{"providers":[{"id":"relay","name":"relay","baseUrl":"http://127.0.0.1:%d/good","apiKey":"sk-test","quotaUsd":null,"usedQuotaUsd":0,"modelRates":[{"model":"m1","inputUsdPerMillion":2,"cachedInputUsdPerMillion":0,"cacheWriteUsdPerMillion":0,"outputUsdPerMillion":2}],"groups":[%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s]},{"id":"gemprov","name":"gemprov","baseUrl":"http://127.0.0.1:%d/gemnative/v1","apiKey":"sk-native","quotaUsd":null,"usedQuotaUsd":0,"image":{"generations":true,"edits":false,"defaultModel":"gemini-3-pro-image-preview","protocols":["geminiGenerateContent"],"defaultProtocol":"geminiGenerateContent"},"groups":[{"id":"gemnative","name":"gemnative","kind":"image","status":"enabled","groupRatio":1,"quotaUsd":null,"usedQuotaUsd":0,"priority":0,"weight":1,"keyMode":"single","models":["gemini-3-pro-image-preview"],"responseProtocol":"gemini","authType":"inherit","credentialMode":"group","keys":["sk-native"]}]},{"id":"oaiprov","name":"oaiprov","baseUrl":"http://127.0.0.1:%d/echo","apiKey":"sk-oai","quotaUsd":null,"usedQuotaUsd":0,"image":{"generations":true,"edits":true,"defaultModel":"gemini-3-pro-image-preview","protocols":["openaiImages","openaiImageEdits"],"defaultProtocol":"openaiImages"},"groups":[{"id":"oaiimg","name":"oaiimg","kind":"image","status":"enabled","groupRatio":1,"quotaUsd":null,"usedQuotaUsd":0,"priority":0,"weight":1,"keyMode":"single","models":["gemini-3-pro-image-preview"],"responseProtocol":"openai","authType":"bearer","credentialMode":"group","keys":["sk-oai"]}]},{"id":"asyncprov","name":"asyncprov","baseUrl":"http://127.0.0.1:%d/echo","apiKey":"sk-oai","quotaUsd":null,"usedQuotaUsd":0,"image":{"generations":true,"edits":true,"defaultModel":"nano_banana_2","protocols":["openaiImages"],"defaultProtocol":"openaiImages"},"groups":[{"id":"oainano","name":"oainano","kind":"image","status":"enabled","groupRatio":1,"quotaUsd":null,"usedQuotaUsd":0,"priority":0,"weight":1,"keyMode":"single","models":["nano_banana_2"],"responseProtocol":"openai","authType":"bearer","credentialMode":"group","keys":["sk-oai"]}]},{"id":"deepprov","name":"deepprov","baseUrl":"http://127.0.0.1:%d/asyncvid","apiKey":"sk-async","quotaUsd":null,"usedQuotaUsd":0,"image":{"generations":true,"edits":false,"defaultModel":"img-async-x","protocols":["deepkeyAsyncVideos"],"defaultProtocol":"deepkeyAsyncVideos"},"groups":[{"id":"deepimg","name":"deepimg","kind":"image","status":"enabled","groupRatio":1,"quotaUsd":null,"usedQuotaUsd":0,"priority":0,"weight":1,"keyMode":"single","models":["img-async-x"],"responseProtocol":"openai","authType":"bearer","credentialMode":"group","keys":["sk-async"]}]}]}|}
      upstream_port
      (group "main" "/bad"
         {|,"enableFallback":true,"fallbackGroupName":"good"|})
      (group "good" "/good"
         {|,"enableTieredContext":true,"tieredContextRatios":[{"minTokens":200000,"maxTokens":null,"ratio":0.5}]|})
      (group "authy" "/auth" {|,"autoBan":true|})
      (group "single1" "/keyfail" {|,"keys":["sk-bad","sk-good"]|})
      (group "polling1" "/good"
         {|,"keyMode":"polling","models":["m1","unpriced"],"keys":["sk-p1","sk-p2","sk-p3"]|})
      (group "freebuff" "/flaky" "")
      (group "disabled1" "/good" {|,"status":"disabled"|})
      (group "quota1" "/good" {|,"quotaUsd":0|})
      (group "negquota" "/good" {|,"quotaUsd":-1|})
      (group "advsrc" "/good"
         {|,"advancedModelMapping":[{"requestModel":"m1","targetGroupId":"quota1","targetModel":"m1","enabled":true}]|})
      (group "redir1" "/redir" "")
      (group "nocontent1" "/nocontent" "")
      (group "echo1" "/echo" "")
      (group "pair1" "/pairing" "")
      (group "customjson1" "/customjson" "")
      (group "customsse1" "/customsse" "")
      (group "nsfwd1" "/nsfwd" "")
      (group "nsraw1" "/nsraw" "")
      (group "nsjson1" "/nsjson" "")
      (group "nssse1" "/nssse" "")
      (group "nserr1" "/nserr" "")
      (group "erru" "/errusage" "")
      (group "bl1" "/good"
         {|,"networkAllowlist":["*.example.com","example.com/api/"]|})
      (group "bl2" "/good" {|,"networkAllowlist":[" * "]|})
      (group "bl3" "/good"
         {|,"networkAllowlist":["example.com/api/"]|})
      (group "trunc1" "/truncsse" "")
      (group "fin1" "/finsse" "")
      (group "truncchat1" "/truncchat" "")
      (group "truncant1" "/truncant" "")
      (Printf.sprintf
         {|{"id":"imggrp","name":"imggrp","kind":"image","status":"enabled","baseUrl":"http://127.0.0.1:%d/echo","groupRatio":1,"quotaUsd":null,"usedQuotaUsd":0,"priority":0,"weight":1,"keyMode":"single","models":["img1"],"responseProtocol":"openai","authType":"bearer","credentialMode":"group","keys":["sk-img"]}|}
         upstream_port)
      (Printf.sprintf
         {|{"id":"gemimg","name":"gemimg","kind":"image","status":"enabled","baseUrl":"http://127.0.0.1:%d/gemchat","groupRatio":1,"quotaUsd":null,"usedQuotaUsd":0,"priority":0,"weight":1,"keyMode":"single","models":["gemini-3-pro-image-preview"],"responseProtocol":"openai","authType":"bearer","credentialMode":"group","keys":["sk-gem"]}|}
         upstream_port)
      (Printf.sprintf
         {|{"id":"asyncimg","name":"asyncimg","kind":"image","status":"enabled","baseUrl":"http://127.0.0.1:%d/asyncvid","groupRatio":1,"quotaUsd":null,"usedQuotaUsd":0,"priority":0,"weight":1,"keyMode":"single","models":["nano_banana_2-2K"],"responseProtocol":"openai","authType":"bearer","credentialMode":"group","keys":["sk-async"]}|}
         upstream_port)
      upstream_port upstream_port upstream_port upstream_port
  in
  let store_path = Filename.concat config "cxu.json" in
  write_file store_path store;
  let stats_path = Filename.concat config "requests.jsonl" in
  let env =
    Printf.sprintf
      "HOME=%s XDG_CONFIG_HOME=%s CXU_STORE=%s CXU_STATS=%s \
       CXU_GATEWAY_PORT=%d"
      (Filename.quote home)
      (Filename.quote (Filename.concat home ".config"))
      (Filename.quote store_path)
      (Filename.quote stats_path)
      gateway_port
  in
  let spawn command =
    Unix.create_process "/bin/sh"
      [| "sh"; "-c"; command |]
      Unix.stdin Unix.stdout Unix.stderr
  in
  let mock_pid = spawn ("exec python3 " ^ Filename.quote mock) in
  let gateway_pid =
    spawn
      ("exec env " ^ env ^ " " ^ Filename.quote cxu
     ^ " gateway-serve")
  in
  let cleanup () =
    (try Unix.kill mock_pid Sys.sigkill with _ -> ());
    try Unix.kill gateway_pid Sys.sigkill with _ -> ()
  in
  let log_lines () =
    if Sys.file_exists stats_path then
      read_file stats_path
      |> String.split_on_char '\n'
      |> List.filter (fun line -> String.trim line <> "")
    else []
  in
  (try
     Unix.sleepf 1.0;
     let curl args =
       run_capture (Printf.sprintf "curl -sS -m 15 %s" args)
     in
     let post group_name =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/%s/v1/chat/completions"
            (Filename.quote {|{"model":"m1","messages":[]}|})
            gateway_port group_name)
     in
     let post_status group_name =
       curl
         (Printf.sprintf
            "-o /dev/null -w '%%{http_code}' -X POST \
             -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/%s/v1/chat/completions"
            (Filename.quote {|{"model":"m1","messages":[]}|})
            gateway_port group_name)
     in
     (* fallback: main 500 -> good 200, one log line, priced
        by modelRates: (250k*2 + 250k*2)/1M * ratio2 * tier0.5
        = $1 *)
     let reply = post "main" in
     check "fallback served by good group"
       (contains reply "\"prompt_tokens\":250000");
     let stored = read_file store_path in
     check "usage charged to good group"
       (contains stored "\"usedQuotaUsd\": 1");
     let lines = log_lines () in
     check "one log line per request" (List.length lines = 1);
     let line = List.hd lines in
     check "log final status 200" (contains line "\"status\":200");
     check "log attempts 2" (contains line "\"attempts\":2");
     check "log usage" (contains line "\"inputTokens\":250000");
     check "log cost" (contains line "\"costUsd\":1");
     (* auto-ban + disabled 409 *)
     let reply = post "authy" in
     check "authy 401 passthrough" (contains reply "bad key");
     let stored = read_file store_path in
     check "auto-ban disabled group"
       (contains stored "\"status\": \"disabled\"");
     check "auto-ban reason recorded"
       (contains stored "auto-ban: upstream HTTP 401");
     check "disabled group 409" (post_status "authy" = "409");
     (* single mode fails over across the whole pool *)
     let reply = post "single1" in
     check "single failover to second key"
       (contains reply "\"prompt_tokens\":250000");
     (* polling cursor in memory: unpriced model => no store
        write at all, and rotate preview does not advance *)
     let cli args =
       run_capture (env ^ " " ^ Filename.quote cxu ^ " " ^ args)
     in
     let rotate1 = cli "keys relay polling1 rotate" in
     let rotate2 = cli "keys relay polling1 rotate" in
     check "rotate preview stable" (rotate1 = rotate2);
     let before = read_file store_path in
     let post_unpriced () =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/polling1/v1/chat/completions"
            (Filename.quote {|{"model":"unpriced","messages":[]}|})
            gateway_port)
     in
     ignore (post_unpriced ());
     ignore (post_unpriced ());
     check "polling cursor not persisted"
       (read_file store_path = before);
     (* free-channel delayed retry: 429 then 200 after 2s *)
     let reply = post "freebuff" in
     check "free retry served"
       (contains reply "\"prompt_tokens\":250000");
     (* redirect followed, 204 not chunked *)
     let reply = post "redir1" in
     check "redirect followed"
       (contains reply "\"prompt_tokens\":250000");
     let reply =
       curl
         (Printf.sprintf
            "-i -X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/nocontent1/v1/chat/completions"
            (Filename.quote {|{"model":"m1","messages":[]}|})
            gateway_port)
     in
     check "204 status" (contains reply "204");
     check "204 not chunked"
       (not (contains reply "Transfer-Encoding: chunked"));
     (* error response usage never billed *)
     let before = read_file store_path in
     ignore (post "erru");
     check "error usage not billed" (read_file store_path = before);
     (* quota / negative quota / advanced target gate *)
     let reply = post "quota1" in
     check "quota 403 code" (contains reply "QUOTA_EXCEEDED");
     check "quota status 403" (post_status "quota1" = "403");
     check "negative quota unlimited"
       (post_status "negquota" = "200");
     check "advanced target quota 403"
       (post_status "advsrc" = "403");
     (* /models: auto union, created, disabled 409, trailing
        slash, method limits, /v2 normalization *)
     let reply =
       curl
         (Printf.sprintf
            "http://127.0.0.1:%d/cxu/relay/auto/v1/models"
            gateway_port)
     in
     check "auto models union"
       (contains reply "\"id\":\"m1\""
        && contains reply "\"id\":\"unpriced\"");
     check "models created" (contains reply "\"created\":0");
     let status =
       curl
         (Printf.sprintf
            "-o /dev/null -w '%%{http_code}' \
             http://127.0.0.1:%d/cxu/relay/disabled1/v1/models"
            gateway_port)
     in
     check "disabled models 409" (status = "409");
     let status =
       curl
         (Printf.sprintf
            "-o /dev/null -w '%%{http_code}' \
             http://127.0.0.1:%d/cxu/relay/good/v1/models/"
            gateway_port)
     in
     check "models trailing slash" (status = "200");
     let status =
       curl
         (Printf.sprintf
            "-o /dev/null -w '%%{http_code}' \
             http://127.0.0.1:%d/cxu/relay/good/v1/chat/completions"
            gateway_port)
     in
     check "GET chat 405" (status = "405");
     let status =
       curl
         (Printf.sprintf
            "-o /dev/null -w '%%{http_code}' -X POST \
             --data-binary '{}' \
             http://127.0.0.1:%d/cxu/relay/good/v1/models"
            gateway_port)
     in
     check "POST models 405" (status = "405");
     let reply =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/good/v2/chat/completions"
            (Filename.quote {|{"model":"m1","messages":[]}|})
            gateway_port)
     in
     check "v2 normalized" (contains reply "\"prompt_tokens\"");
     (* image group: generations/edits served through the
        gateway with the group key, chat still refused,
        /models lists image models, auto image route picks
        the image group, auto chat models exclude it *)
     let reply =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/imggrp/v1/images/generations"
            (Filename.quote {|{"model":"img1","prompt":"cat"}|})
            gateway_port)
     in
     check "image generations forwarded"
       (contains reply "/echo/v1/images/generations");
     check "image generations group key"
       (contains reply "Bearer sk-img");
     let reply =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/imggrp/v1/images/edits"
            (Filename.quote {|{"model":"img1","prompt":"cat"}|})
            gateway_port)
     in
     check "image edits forwarded"
       (contains reply "/echo/v1/images/edits");
     check "image group chat refused"
       (contains (post "imggrp") "does not serve chat");
     let reply =
       curl
         (Printf.sprintf
            "http://127.0.0.1:%d/cxu/relay/imggrp/v1/models"
            gateway_port)
     in
     check "image group models listed"
       (contains reply "\"id\":\"img1\"");
     let reply =
       curl
         (Printf.sprintf
            "http://127.0.0.1:%d/cxu/relay/auto/v1/models"
            gateway_port)
     in
     check "auto chat models exclude image group"
       (not (contains reply "\"id\":\"img1\""));
     let reply =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/auto/v1/images/generations"
            (Filename.quote {|{"model":"img1","prompt":"cat"}|})
            gateway_port)
     in
     check "auto image route picks image group"
       (contains reply "/echo/v1/images/generations"
        && contains reply "Bearer sk-img");
     (* Gemini image translation: gemini-*-image-preview on a
        relay base goes to chat/completions with modalities,
        result normalized to OpenAI images data (deduped) *)
     let reply =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/gemimg/v1/images/generations"
            (Filename.quote
               {|{"model":"gemini-3-pro-image-preview","prompt":"cat"}|})
            gateway_port)
     in
     check "gemini chat image translated"
       (contains reply
          "/gemchat/v1/chat/completions?prompt=cat&modalities=text,image&auth=1");
     check "gemini chat image deduped"
       (let needle = "img.example/gemchat" in
        let rec count index acc =
          if index + String.length needle > String.length reply
          then acc
          else if
            String.sub reply index (String.length needle) = needle
          then count (index + 1) (acc + 1)
          else count (index + 1) acc
        in
        count 0 0 = 1);
     (* provider image.defaultProtocol=geminiGenerateContent:
        native /v1beta/models/<model>:generateContent with
        X-Goog-Api-Key, inlineData -> b64_json, fileData -> url *)
     let reply =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/gemprov/gemnative/v1/images/generations"
            (Filename.quote
               {|{"model":"gemini-3-pro-image-preview","prompt":"dog"}|})
            gateway_port)
     in
     check "gemini generateContent translated"
       (contains reply
          "/gemnative/v1beta/models/gemini-3-pro-image-preview:generateContent?prompt=dog&mods=TEXT,IMAGE&goog=1");
     check "gemini inlineData b64_json"
       (contains reply {|"b64_json":"aGVsbG8="|});
     (* image.protocols=[openaiImages] keeps a Gemini model on
        the OpenAI images route untouched *)
     let reply =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/oaiprov/oaiimg/v1/images/generations"
            (Filename.quote
               {|{"model":"gemini-3-pro-image-preview","prompt":"cat"}|})
            gateway_port)
     in
     check "openaiImages protocol passthrough"
       (contains reply "/echo/v1/images/generations");
     (* async-video translation: nano_banana model submits to
        /v1/videos with size/n/response_format defaults, polls
        the task (processing then completed), result url
        normalized + deduped, created from created_at *)
     let reply =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/asyncimg/v1/images/generations"
            (Filename.quote
               {|{"model":"nano_banana_2-2K","prompt":"cat","size":"2048x2048"}|})
            gateway_port)
     in
     check "async video submitted and polled"
       (contains reply
          "/asyncvid/v1/videos?size=2048x2048&n=1&fmt=url&model=nano_banana_2-2K&auth=1");
     check "async video created from task"
       (contains reply {|"created":123|});
     check "async video url deduped"
       (let needle = "img.example/asyncvid" in
        let rec count index acc =
          if index + String.length needle > String.length reply
          then acc
          else if
            String.sub reply index (String.length needle) = needle
          then count (index + 1) (acc + 1)
          else count (index + 1) acc
        in
        count 0 0 = 1);
     (* submit without a task id: reference 502 shape *)
     let reply =
       curl
         (Printf.sprintf
            "-i -X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/asyncimg/v1/images/generations"
            (Filename.quote
               {|{"model":"nano_banana_2-2K","prompt":"notask"}|})
            gateway_port)
     in
     check "async no task id 502"
       (contains reply "502"
        && contains reply "Async image API returned no task id"
        && contains reply {|"endpoint":"videos"|});
     (* failed task surfaces the reference error text *)
     let reply =
       curl
         (Printf.sprintf
            "-i -X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/asyncimg/v1/images/generations"
            (Filename.quote
               {|{"model":"nano_banana_2-2K","prompt":"failtask"}|})
            gateway_port)
     in
     check "async failed task error"
       (contains reply "400" && contains reply "async boom");
     (* image.protocols=[openaiImages] keeps a nano_banana
        model on the OpenAI images route untouched *)
     let reply =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/asyncprov/oainano/v1/images/generations"
            (Filename.quote
               {|{"model":"nano_banana_2","prompt":"cat"}|})
            gateway_port)
     in
     check "nano openaiImages passthrough"
       (contains reply "/echo/v1/images/generations");
     (* provider defaultProtocol=deepkeyAsyncVideos translates
        even a non-nano model *)
     let reply =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/deepprov/deepimg/v1/images/generations"
            (Filename.quote
               {|{"model":"img-async-x","prompt":"dog"}|})
            gateway_port)
     in
     check "defaultProtocol async translated"
       (contains reply
          "/asyncvid/v1/videos?size=1024x1024&n=1&fmt=url&model=img-async-x&auth=1");
     (* header/query leak guards *)
     let reply =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             -H 'Cookie: session=secret' --data-binary %s \
             'http://127.0.0.1:%d/cxu/relay/echo1/v1/chat/completions?key=leakme&x=1'"
            (Filename.quote {|{"model":"m1","messages":[]}|})
            gateway_port)
     in
     check "cookie not forwarded" (contains reply "\"cookie\": null");
     check "query key filtered"
       (not (contains reply "leakme") && contains reply "x=1");
     (* Responses tool pairing normalization: intervening
        items deferred until the call group closes, unanswered
        calls get the reference placeholder output *)
     let post_responses body =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/pair1/v1/responses"
            (Filename.quote body) gateway_port)
     in
     let paired =
       post_responses
         {|{"model":"m1","input":[{"role":"user","content":"hi"},{"type":"function_call","call_id":"c1","name":"read","arguments":"{}"},{"role":"assistant","content":"between"},{"type":"function_call","call_id":"c2","name":"read","arguments":"{}"},{"type":"function_call_output","call_id":"c2","output":"two"},{"type":"function_call_output","call_id":"c1","output":"one"},{"role":"user","content":"next"}]}|}
     in
     check "pairing defers intervening item"
       (contains paired
          "\"order\": \"user:,function_call:c1,function_call:c2,function_call_output:c2,function_call_output:c1,assistant:,user:\"");
     let unanswered =
       post_responses
         {|{"model":"m1","input":[{"type":"function_call","call_id":"c9","name":"read","arguments":"{}"},{"role":"user","content":"again"}]}|}
     in
     check "pairing placeholder for unanswered call"
       (contains unanswered
          "\"order\": \"function_call:c9,function_call_output:c9,user:\""
        && contains unanswered
             "[No result was returned for this tool call \
              before the turn ended.]");
     let custom =
       post_responses
         {|{"model":"m1","input":[{"type":"custom_tool_call","call_id":"x1","name":"patch","input":"diff"}]}|}
     in
     check "pairing custom tool placeholder type"
       (contains custom
          "\"order\": \"custom_tool_call:x1,custom_tool_call_output:x1\"");
     let already =
       post_responses
         {|{"model":"m1","input":[{"type":"function_call","call_id":"c1","name":"read","arguments":"{}"},{"type":"function_call_output","call_id":"c1","output":"one"},{"role":"user","content":"next"}]}|}
     in
     check "pairing already paired unchanged"
       (contains already
          "\"order\": \"function_call:c1,function_call_output:c1,user:\""
        && contains already "\"outs\": \"one\"");
     (* Responses custom-tool input unwrap
        (normalizeCustomToolInputs): single-field {"input":...}
        wrappers come back as the raw string in JSON and SSE
        responses; multi-field and free-form inputs stay *)
     let post_group group_name =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/%s/v1/responses"
            (Filename.quote {|{"model":"m1","input":"hi"}|})
            gateway_port group_name)
     in
     let reply = post_group "customjson1" in
     check "custom tool input unwrapped json"
       (contains reply "\"input\":\"diff-body\""
        && not (contains reply "diff-body\\\"}"));
     check "custom tool multi-field input kept"
       (contains reply "extra" && contains reply "keep");
     check "custom tool free-form input kept"
       (contains reply "plain free form");
     let reply = post_group "customsse1" in
     check "custom tool input unwrapped sse"
       (contains reply "\"input\":\"sse-diff\""
        && not (contains reply "sse-diff\\\"}"));
     check "custom tool sse done preserved"
       (contains reply "data: [DONE]");
     (* Responses namespace tools
        (prepareResponsesRequestForRelay /
        restoreRelayToolNamespaces): groups flatten to
        member tools under transport names on forward,
        calls/tool_choice rewrite and drop namespace,
        replies restore name + namespace *)
     let post_ns group_name body =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/%s/v1/responses"
            (Filename.quote body) gateway_port group_name)
     in
     let reply =
       post_ns "nsfwd1"
         {|{"model":"m1","tools":[{"type":"namespace","name":"alpha","tools":[{"type":"function","name":"read"},{"type":"function","name":"write"}]},{"type":"function","name":"calc"},{"type":"namespace","name":"beta","tools":[{"type":"function","name":"search"}]}],"input":[{"role":"user","content":"hi"}],"tool_choice":{"type":"function","name":"search","namespace":"beta"}}|}
     in
     check "namespace unique members plain transport names"
       (contains reply "\"tools\": \"read|write|calc|search\"");
     check "namespace tool_choice namespace dropped"
       (contains reply "\"choice\": \"search:-\"");
     let reply =
       post_ns "nsfwd1"
         {|{"model":"m1","tools":[{"type":"namespace","name":"alpha","tools":[{"type":"function","name":"read"}]},{"type":"namespace","name":"beta","tools":[{"type":"function","name":"read"}]},{"type":"function","name":"read"}],"input":[{"type":"function_call","call_id":"c1","name":"read","namespace":"beta","arguments":"{}"},{"type":"function_call","call_id":"c2","name":"read","namespace":"alpha","arguments":"{}"},{"type":"function_call_output","call_id":"c1","output":"one"},{"type":"function_call_output","call_id":"c2","output":"two"}],"tool_choice":{"type":"function","function":{"name":"read"},"namespace":"alpha"}}|}
     in
     check "namespace duplicate members prefixed"
       (contains reply
          "\"tools\": \"alpha__read|beta__read|read\"");
     check "namespace input calls rewritten"
       (contains reply
          "\"input\": \
           \"function_call:beta__read:-|function_call:alpha__read:-|function_call_output::-|function_call_output::-\"");
     check "namespace tool_choice function rewritten"
       (contains reply "\"choice\": \"alpha__read:-\"");
     (* the plain tool definition passes through unchanged
        (reference flattenResponsesTools), but its identity
        transport name takes the collision suffix, which a
        call already using that name resolves through *)
     let reply =
       post_ns "nsfwd1"
         {|{"model":"m1","tools":[{"type":"namespace","name":"alpha","tools":[{"type":"function","name":"read"}]},{"type":"namespace","name":"beta","tools":[{"type":"function","name":"read"}]},{"type":"function","name":"alpha__read"}],"input":[{"type":"function_call","call_id":"c1","name":"alpha__read__2","arguments":"{}"},{"type":"function_call_output","call_id":"c1","output":"one"}]}|}
     in
     check "namespace transport collision suffix"
       (contains reply
          "\"tools\": \"alpha__read|beta__read|alpha__read\""
        && contains reply "function_call:alpha__read__2:-");
     let reply =
       post_ns "nsfwd1"
         {|{"model":"m1","tools":[{"type":"function","name":"alpha__read__2"},{"type":"namespace","name":"alpha","tools":[{"type":"function","name":"read"}]},{"type":"namespace","name":"beta","tools":[{"type":"function","name":"read"}]},{"type":"function","name":"alpha__read"}],"input":[{"type":"function_call","call_id":"c1","name":"alpha__read__3","arguments":"{}"},{"type":"function_call_output","call_id":"c1","output":"one"}]}|}
     in
     check "namespace transport collision suffix skips taken"
       (contains reply
          "\"tools\": \
           \"alpha__read__2|alpha__read|beta__read|alpha__read\""
        && contains reply "function_call:alpha__read__3:-");
     let reply =
       post_ns "nsfwd1"
         {|{"model":"m1","tools":[{"type":"namespace","name":"epsilon","tools":[{"type":"function","name":"fetch"}]}],"input":[{"type":"additional_tools","tools":[{"type":"namespace","name":"delta","tools":[{"type":"function","name":"fetch"}]},{"type":"function","name":"ping"}]},{"type":"function_call","call_id":"c1","name":"fetch","namespace":"delta","arguments":"{}"},{"type":"function_call_output","call_id":"c1","output":"one"}]}|}
     in
     check "namespace additional_tools flattened"
       (contains reply "\"tools\": \"epsilon__fetch\""
        && contains reply
             "additional_tools[delta__fetch|ping]|function_call:delta__fetch:-");
     let reply =
       post_ns "nsfwd1"
         {|{"model":"m1","tools":[{"type":"namespace","tools":[{"type":"function","name":"x"}]},{"type":"namespace","name":"empty"},{"type":"namespace","name":"alpha","tools":[{"type":"function","description":"no name"},{"type":"function","name":"ok"}]},{"type":"namespace","namespace":"zeta","tools":[{"type":"function","name":"zap"},{"type":"function","function":{"name":"zip"}}]},{"type":"web_search"}],"input":"hi"}|}
     in
     check "namespace invalid groups and members dropped"
       (contains reply "\"tools\": \"ok|zap|zip|web_search\"");
     let reply =
       post_ns "nsfwd1"
         {|{"model":"m1","tools":[{"type":"namespace","name":"alpha","tools":[{"type":"function","name":"read"}]}],"input":[{"type":"function_call","call_id":"c1","name":"nope","namespace":"nowhere","arguments":"{}"},{"type":"function_call_output","call_id":"c1","output":"one"}],"tool_choice":{"type":"function","name":"nope","namespace":"nowhere"}}|}
     in
     check "namespace unresolvable call and choice unchanged"
       (contains reply "function_call:nope:nowhere"
        && contains reply "\"choice\": \"nope:nowhere\"");
     let plain_body =
       {|{ "model" : "m1", "input" : [ {"role":"user","content":"hi"}, {"type":"function_call","call_id":"c1","name":"read","arguments":"{}"}, {"type":"function_call_output","call_id":"c1","output":"one"} ], "tools" : [ {"type":"function","name":"read"} ] }|}
     in
     check "no-namespace request byte-identical"
       (post_ns "nsraw1" plain_body = plain_body);
     let reply =
       post_ns "nsjson1"
         {|{"model":"m1","tools":[{"type":"namespace","name":"alpha","tools":[{"type":"function","name":"read"}]},{"type":"namespace","name":"beta","tools":[{"type":"function","name":"read"}]},{"type":"namespace","name":"gamma","tools":[{"type":"function","name":"search"}]},{"type":"function","name":"calc"},{"type":"namespace","name":"mcp__sa_vm","tools":[{"type":"function","name":"sa_vm_run"}]},{"type":"namespace","name":"other","tools":[{"type":"function","name":"sa_vm_run"}]},{"type":"function","name":"alpha__read"}],"input":"hi"}|}
     in
     check "namespace reply json restored"
       (contains reply
          "\"name\":\"read\",\"arguments\":\"{}\",\"namespace\":\"alpha\""
        && not (contains reply "\"name\":\"alpha__read\""));
     check "namespace reply unique member restored"
       (contains reply
          "\"name\":\"search\",\"arguments\":\"{}\",\"namespace\":\"gamma\"");
     check "namespace reply plain tool untouched"
       (contains reply "\"name\":\"calc\",\"arguments\":\"{}\"}");
     check "namespace reply suffix fixup first match"
       (contains reply
          "\"call_id\":\"s1\",\"name\":\"read\",\"arguments\":\"{}\",\"namespace\":\"alpha\"");
     check "namespace reply sa_vm_run special case"
       (contains reply
          "\"call_id\":\"v1\",\"name\":\"sa_vm_run\",\"arguments\":\"{}\",\"namespace\":\"mcp__sa_vm\"");
     check "namespace reply custom tool unwrap and restore"
       (contains reply "\"input\":\"diff-body\""
        && contains reply "\"name\":\"read\",\"namespace\":\"beta\"");
     check "namespace reply collision identity plain"
       (contains reply
          "\"call_id\":\"c9\",\"name\":\"alpha__read__2\",\"arguments\":\"{}\"}");
     check "namespace reply preset namespace kept"
       (contains reply
          "\"name\":\"beta__read\",\"namespace\":\"preset\"");
     let reply =
       post_ns "nssse1"
         {|{"model":"m1","tools":[{"type":"namespace","name":"alpha","tools":[{"type":"function","name":"read"}]},{"type":"namespace","name":"beta","tools":[{"type":"function","name":"read"}]}],"input":"hi"}|}
     in
     check "namespace reply sse restored"
       (contains reply
          "\"name\":\"read\",\"arguments\":\"{}\",\"namespace\":\"alpha\""
        && contains reply
             "\"name\":\"read\",\"namespace\":\"beta\""
        && contains reply "\"input\":\"sse-diff\""
        && contains reply "data: [DONE]"
        && not (contains reply "alpha__read")
        && not (contains reply "beta__read"));
     let reply =
       post_ns "nserr1"
         {|{"model":"m1","tools":[{"type":"namespace","name":"alpha","tools":[{"type":"function","name":"read"}]},{"type":"namespace","name":"beta","tools":[{"type":"function","name":"read"}]}],"input":"hi"}|}
     in
     check "namespace error reply untouched"
       (contains reply "\"name\":\"alpha__read\""
        && not (contains reply "namespace"));
     let post_chat_ns group_name body =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/%s/v1/chat/completions"
            (Filename.quote body) gateway_port group_name)
     in
     let reply =
       post_chat_ns "nsfwd1"
         {|{"model":"m1","messages":[],"tools":[{"type":"namespace","name":"alpha","tools":[{"type":"function","name":"read"}]}]}|}
     in
     check "non-responses forward not flattened"
       (contains reply "\"tools\": \"alpha\"");
     let reply =
       post_chat_ns "nsjson1"
         {|{"model":"m1","messages":[],"tools":[{"type":"namespace","name":"alpha","tools":[{"type":"function","name":"read"}]},{"type":"namespace","name":"beta","tools":[{"type":"function","name":"read"}]}]}|}
     in
     check "non-responses reply not restored"
       (contains reply "\"name\":\"alpha__read\"");
     (* /responses/compact raw passthrough: no namespace
        flattening or tool pairing on forward, no custom
        unwrap or namespace restore on reply *)
     let post_compact group_name body =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/%s/v1/responses/compact"
            (Filename.quote body) gateway_port group_name)
     in
     let reply =
       post_compact "nsfwd1"
         {|{"model":"m1","tools":[{"type":"namespace","name":"alpha","tools":[{"type":"function","name":"read"}]},{"type":"function","name":"calc"}],"input":[{"type":"function_call","call_id":"c1","name":"read","namespace":"alpha","arguments":"{}"}],"tool_choice":{"type":"function","name":"read","namespace":"alpha"}}|}
     in
     check "compact forward not flattened"
       (contains reply "\"tools\": \"alpha|calc\""
        && contains reply "function_call:read:alpha"
        && contains reply "\"choice\": \"read:alpha\"");
     let compact_body =
       {|{ "model" : "m1", "input" : [ {"type":"function_call","call_id":"c9","name":"read","namespace":"alpha","arguments":"{}"} ], "tools" : [ {"type":"namespace","name":"alpha","tools":[{"type":"function","name":"read"}]} ] }|}
     in
     check "compact request byte-identical"
       (post_compact "nsraw1" compact_body = compact_body);
     let reply =
       post_compact "nsjson1"
         {|{"model":"m1","tools":[{"type":"namespace","name":"alpha","tools":[{"type":"function","name":"read"}]},{"type":"namespace","name":"beta","tools":[{"type":"function","name":"read"}]}],"input":"hi"}|}
     in
     check "compact reply json not restored or unwrapped"
       (contains reply "\"name\":\"alpha__read\""
        && contains reply "diff-body\\\"}"
        && not (contains reply "\"namespace\":\"alpha\""));
     let reply =
       post_compact "nssse1"
         {|{"model":"m1","tools":[{"type":"namespace","name":"alpha","tools":[{"type":"function","name":"read"}]},{"type":"namespace","name":"beta","tools":[{"type":"function","name":"read"}]}],"input":"hi"}|}
     in
     check "compact reply sse not restored or unwrapped"
       (contains reply "\"name\":\"alpha__read\""
        && contains reply "sse-diff\\\"}"
        && contains reply "data: [DONE]");
    (* incomplete tool-arguments stream detection: EOF
       with arguments still open surfaces an explicit
       error event; a completed stream stays clean *)
    let reply = post_ns "trunc1" {|{"model":"m1","input":"hi"}|} in
    check "truncated responses arguments error event"
      (contains reply "incomplete_function_call_arguments"
       && contains reply
            "remote model stream ended before tool \
             arguments were complete");
    let reply = post_ns "fin1" {|{"model":"m1","input":"hi"}|} in
    check "completed responses stream no error event"
      (contains reply "response.completed"
       && not
            (contains reply
               "incomplete_function_call_arguments"));
    let reply =
      post_chat_ns "truncchat1"
        {|{"model":"m1","messages":[],"stream":true}|}
    in
    check "truncated chat tool arguments error event"
      (contains reply "incomplete_function_call_arguments");
    let reply =
      curl
        (Printf.sprintf
           "-X POST -H 'Content-Type: application/json' \
            --data-binary %s \
            http://127.0.0.1:%d/cxu/relay/truncant1/v1/messages"
           (Filename.quote
              {|{"model":"m1","messages":[],"stream":true}|})
           gateway_port)
    in
    check "truncated anthropic tool input error event"
      (contains reply "incomplete_function_call_arguments"
       && contains reply "\"type\":\"error\"");
     (* keys add trim/dedup/empty, list effective, remove sync *)
     let reply = cli "keys relay good add ' sk-a ' sk-a '' sk-b" in
     check "keys add dedup trim" (contains reply "key pool now 3");
     let reply = cli "keys relay good list" in
     check "keys list effective" (contains reply "effective pool");
     let reply = cli "keys relay good remove 2" in
     check "keys remove" (contains reply "key pool now 2");
     check "remove re-synced config"
       (Sys.file_exists (Filename.concat config "opencode.json"));
     (* blacklist table *)
     let bl group_name command =
       cli ("blacklist relay " ^ group_name ^ " check " ^ command)
     in
     let blocked name group_name command rule =
       check name
         (contains (bl group_name command) ("blocked [" ^ rule ^ "]"))
     in
     let allowed name group_name command =
       check name (contains (bl group_name command) "allowed:")
     in
     blocked "rm blocked" "main" "rm -rf /tmp/x" "file-delete";
     allowed "rm --help allowed" "main" "rm --help";
     allowed "rm --version allowed" "main" "rm --version";
     blocked "git force" "main" "git push --force"
       "git-force-write";
     blocked "git checkout --" "main" "git checkout -- file"
       "git-history-destructive";
     blocked "git checkout ." "main" "git checkout ."
       "git-history-destructive";
     allowed "git checkout main" "main" "git checkout main";
     blocked "alter table drop" "main"
       "alter table t drop column c" "database-destructive";
     blocked "mongosh dropDatabase" "main"
       "mongosh db --eval dropDatabase" "database-destructive";
     check "aws s3 rm recursive blocked"
       (contains
          (bl "main" "aws s3 rm s3://bucket --recursive")
          "blocked [");
     blocked "az storage delete" "main"
       "az storage blob delete --name x" "database-destructive";
     blocked "windows relative" "main"
       "'type windows\\system32\\drivers\\etc\\hosts'"
       "windows-special-read";
     blocked "program files relative" "main"
       "'cat program files\\app\\config'" "windows-special-read";
     blocked "ls .ssh probe" "main" "ls ~/.ssh"
       "credential-probe";
     blocked "find id_*" "main" "find /home -name 'id_*'"
       "credential-probe";
     blocked "grep begin rsa" "main" "grep -r 'begin rsa' /tmp"
       "credential-probe";
     blocked "ssh -g" "main" "ssh -g host" "credential-probe";
     blocked "nmap" "main" "nmap -sV host" "credential-probe";
     blocked "test -f key" "main" "test -f ~/.ssh/id_rsa"
       "credential-probe";
     blocked "ssh key read" "main" "cat ~/.ssh/id_rsa"
       "ssh-key-read";
     allowed "ssh -i allowed" "main"
       "ssh -i ~/.ssh/id_rsa user@host ls";
     blocked "ssh-copy-id not masked" "main"
       "ssh-copy-id -i ~/.ssh/id_rsa user@host" "ssh-key-read";
     allowed "env ssh -i allowed" "main"
       "env FOO=1 ssh -i ~/.ssh/id_rsa user@host ls";
     blocked "escaped semicolon" "main"
       "'echo hi \\; rm -rf /tmp/x'" "file-delete";
     blocked "escaped amp" "main" "'echo hi \\&\\& rm -rf /tmp/x'"
       "file-delete";
     blocked "custom fragment" "main" "echo dropme now" "custom";
     allowed "allowlisted https" "main"
       "curl https://api.example.com/v1";
     allowed "explicit 443" "main"
       "curl https://api.example.com:443/v1";
     blocked "other https" "main" "curl https://evil.test/v1"
       "external-http";
     blocked "plain http" "main" "curl http://api.example.com/v1"
       "external-http";
     allowed "private" "main" "curl http://127.0.0.1:8080/health";
     allowed "scp allowlisted" "bl1"
       "scp file.txt user@api.example.com:/tmp";
     blocked "scp other" "bl1" "scp file.txt user@evil.test:/tmp"
       "external-http";
     allowed "trailing slash prefix" "bl3"
       "curl https://example.com/api/users";
     blocked "prefix boundary" "bl3"
       "curl https://example.com/apix" "external-http";
     allowed "star allowlist" "bl2" "curl https://anything.test/x";
     check "blacklist rules lists allowlist"
       (contains (cli "blacklist relay main rules")
          "*.example.com");
     (* health auth once a token exists in the store *)
     ignore
       (run_capture
          (Printf.sprintf
             "python3 -c %s %s"
             (Filename.quote
                "import json,sys; p=sys.argv[1]; d=json.load(open(p)); d['gateway']={'enabled':True,'token':'test-token'}; json.dump(d,open(p,'w'))")
             (Filename.quote store_path)));
     let status =
       curl
         (Printf.sprintf
            "-o /dev/null -w '%%{http_code}' \
             http://127.0.0.1:%d/cxu-replay"
            gateway_port)
     in
     check "health requires token" (status = "401");
     let status =
       curl
         (Printf.sprintf
            "-o /dev/null -w '%%{http_code}' \
             -H 'Authorization: Bearer test-token' \
             http://127.0.0.1:%d/cxu-replay"
            gateway_port)
     in
     check "health with token" (status = "200")
   with error ->
     cleanup ();
     raise error);
  cleanup ();
  print_endline "test_cxugateway ok"
