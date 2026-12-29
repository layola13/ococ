(* cxu gateway enforcement: fallback routing, structured
   usage pricing (modelRates), auto-ban, disabled/quota
   gates, advanced-mapping target gates, single-mode
   failover, in-memory polling cursor, free-channel delayed
   retry, redirects, 204 framing, /models shape, method and
   /v2 routing, header/query leak guards, one log line per
   request, keys commands, health auth, Responses
   namespace-tool flatten/restore, Anthropic Messages ->
   OpenAI Chat canonical translation, and the command
   blacklist policy table, and the CLI store lock. Local
   127.0.0.1 mock only. *)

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

        elif self.path.startswith('/xpresp'):
            req=json.loads(raw or b'{}')
            ws_block={'type':'web_search_tool_result','tool_use_id':'srvtoolu_1','content':[{'type':'web_search_result','url':'https://example.test/web-one','title':'Web One','encrypted_content':'enc-web-1','page_age':'2026-12-01'},{'type':'web_search_result','url':'https://example.test/web-two','title':'Web Two','encrypted_content':'enc-web-2','page_age':None}]}
            ws_probe='web-search-probe' in raw.decode('utf-8','ignore')
            st_block={'type':'server_tool_use','id':'srvtoolu_1','name':'web_search','input':{'query':'ocaml docs','options':{'limit':3,'safe':True}}}
            st_probe='server-tool-probe' in raw.decode('utf-8','ignore')
            wf_block={'type':'web_fetch_tool_result','tool_use_id':'srvtoolu_3','content':{'type':'web_fetch_result','url':'https://example.test/fetch-one','retrieved_at':'2026-12-02T03:04:05Z','content':{'type':'document','title':'Fetch One','context':'fetched page context','citations':{'enabled':True},'source':{'type':'text','media_type':'text/plain','data':'fetched page body'}}}}
            wf_probe='web-fetch-probe' in raw.decode('utf-8','ignore')
            ce_block={'type':'code_execution_tool_result','tool_use_id':'srvtoolu_6','content':{'type':'code_execution_result','stdout':'ce stdout','stderr':'ce warning','return_code':0,'content':[{'type':'code_execution_output','file_id':'file_ce1'}]}}
            ce_probe='code-execution-probe' in raw.decode('utf-8','ignore')
            ts_block={'type':'tool_search_tool_result','tool_use_id':'srvtoolu_12','content':{'type':'tool_search_tool_search_result','tool_references':[{'type':'tool_reference','tool_name':'get_weather'},{'type':'tool_reference','tool_name':'search_docs'}]}}
            ts_probe='tool-search-probe' in raw.decode('utf-8','ignore')
            adv_block={'type':'advisor_tool_result','tool_use_id':'srvtoolu_16','content':{'type':'advisor_result','text':'advise: split the work','stop_reason':'end_turn'}}
            adv_probe='advisor-probe' in raw.decode('utf-8','ignore')
            vr_block={'type':'video_read_call','id':'vr1','call_id':'call_vr1','status':'completed','execution':'client','video_id':'checkout','start_seconds':1,'end_seconds':3,'modalities':['frames','audio'],'frames':{'fps':2,'size':{'width':768,'height':432},'crop':{'x':0,'y':0,'width':1280,'height':720}},'compression':0.8}
            vr_out_block={'type':'video_read_call_output','id':'vro1','call_id':'call_vr1','execution':'client','status':'completed','output':{'frames':[{'timestamp_seconds':1.5,'image_url':'data:image/jpeg;base64,AAAA'}],'audio':{'start_seconds':1,'audio_url':'data:audio/wav;base64,BBBB'}}}
            vr_probe='video-read-probe' in raw.decode('utf-8','ignore')
            open(%S,'w').write(json.dumps({'path':self.path,'req':req,'xkey':self.headers.get('x-api-key')}))
            if self.path.endswith('/messages'):
                self.reply(200,json.dumps({'id':'msg_c','type':'message','role':'assistant','model':req.get('model'),'content':[{'type':'text','text':'native claude'}],'stop_reason':'end_turn','usage':{'input_tokens':3,'output_tokens':2}}).encode())
            elif req.get('stream'):
                evs=[
                 {'type':'response.created','response':{'id':'r1','model':'resp-model','status':'in_progress','output':[]}},
                 {'type':'response.reasoning_summary_text.delta','delta':'think '},
                 {'type':'response.output_text.delta','delta':'Hel'},
                 {'type':'response.output_text.delta','delta':'lo'},
                 {'type':'response.output_text.annotation.added','annotation_index':0,'content_index':0,'output_index':0,'annotation':{'type':'char_location','cited_text':'spec','document_index':0,'document_title':'Spec Doc','start_char_index':0,'end_char_index':4,'file_id':None}},
                 {'type':'response.output_item.added','output_index':1,'item':{'type':'function_call','call_id':'call_r','name':'read','arguments':''}},
                 {'type':'response.function_call_arguments.delta','output_index':1,'item_id':'fc1','delta':'{"path":'},
                 {'type':'response.function_call_arguments.delta','output_index':1,'item_id':'fc1','delta':'"z.txt"}'},
                 {'type':'response.completed','response':{'id':'r1','model':'resp-model','status':'completed','output':[{'type':'function_call','call_id':'call_r','name':'read','arguments':'{"path":"z.txt"}'}],'usage':{'input_tokens':40,'output_tokens':9,'input_tokens_details':{'cached_tokens':10,'cache_write_tokens':2}}}}]
                if ws_probe: evs.insert(5,{'type':'response.output_item.done','output_index':2,'item':ws_block})
                if st_probe: evs.insert(5,{'type':'response.output_item.done','output_index':2,'item':st_block})
                if wf_probe: evs.insert(5,{'type':'response.output_item.done','output_index':2,'item':wf_block})
                if ce_probe: evs.insert(5,{'type':'response.output_item.done','output_index':2,'item':ce_block})
                if ts_probe: evs.insert(5,{'type':'response.output_item.done','output_index':2,'item':ts_block})
                if adv_probe: evs.insert(5,{'type':'response.output_item.done','output_index':2,'item':adv_block})
                if vr_probe: evs[5:5]=[{'type':'response.output_item.added','output_index':2,'item':dict(vr_block,status='in_progress')},{'type':'response.output_item.done','output_index':2,'item':vr_block},{'type':'response.output_item.done','output_index':3,'item':vr_out_block}]
                body=(''.join('data: '+json.dumps(e)+'\n\n' for e in evs)+'data: [DONE]\n\n').encode()
                self.send_response(200); self.send_header('Content-Type','text/event-stream'); self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body)
            else:
                body=json.dumps({'id':'r1','model':'resp-model','status':'completed','output':[{'type':'reasoning','summary':[{'type':'summary_text','text':'resp think'}]},{'type':'message','content':[{'type':'output_text','text':'resp hello','annotations':[{'type':'char_location','cited_text':'spec','document_index':0,'document_title':'Spec Doc','start_char_index':0,'end_char_index':4,'file_id':None},{'type':'url_citation','url':'https://example.test/spec','title':'Spec Doc','start_index':0,'end_index':4}]}]},{'type':'function_call','call_id':'call_r','name':'read','arguments':'{"path":"z.txt"}'}],'usage':{'input_tokens':40,'output_tokens':9,'input_tokens_details':{'cached_tokens':10,'cache_write_tokens':2}}}).encode()
                if ws_probe:
                    d=json.loads(body); d['output'][1]['content'].append(ws_block); body=json.dumps(d).encode()
                if st_probe:
                    d=json.loads(body); d['output'][1]['content'].append(st_block); body=json.dumps(d).encode()
                if wf_probe:
                    d=json.loads(body); d['output'][1]['content'].append(wf_block); body=json.dumps(d).encode()
                if ce_probe:
                    d=json.loads(body); d['output'][1]['content'].append(ce_block); body=json.dumps(d).encode()
                if ts_probe:
                    d=json.loads(body); d['output'][1]['content'].append(ts_block); body=json.dumps(d).encode()
                if adv_probe:
                    d=json.loads(body); d['output'][1]['content'].append(adv_block); body=json.dumps(d).encode()
                if vr_probe:
                    d=json.loads(body); d['output'][1:1]=[vr_block,vr_out_block]; body=json.dumps(d).encode()
                self.reply(200,body)
        elif self.path.startswith('/xpant'):
            req=json.loads(raw or b'{}')
            open(%S,'w').write(json.dumps({'path':self.path,'req':req}))
            sr_cite={'type':'search_result_location','cited_text':'found spec','source':'https://example.test/search-spec','title':'Search Spec','search_result_index':0,'start_block_index':0,'end_block_index':1}
            sr_block={'type':'search_result','source':'https://example.test/search-spec','title':'Search Spec','content':[{'type':'text','text':'found spec','citations':[sr_cite]}]}
            sr_probe='search-result-probe' in raw.decode('utf-8','ignore')
            ws_block={'type':'web_search_tool_result','tool_use_id':'srvtoolu_1','content':[{'type':'web_search_result','url':'https://example.test/web-one','title':'Web One','encrypted_content':'enc-web-1','page_age':'2026-12-01'},{'type':'web_search_result','url':'https://example.test/web-two','title':'Web Two','encrypted_content':'enc-web-2','page_age':None}]}
            ws_err_block={'type':'web_search_tool_result','tool_use_id':'srvtoolu_2','content':{'type':'web_search_tool_result_error','error_code':'max_uses_exceeded'}}
            ws_probe='web-search-probe' in raw.decode('utf-8','ignore')
            ws_err_probe='web-search-error-probe' in raw.decode('utf-8','ignore')
            st_block={'type':'server_tool_use','id':'srvtoolu_1','name':'web_search','input':{'query':'ocaml docs','options':{'limit':3,'safe':True}}}
            st_probe='server-tool-probe' in raw.decode('utf-8','ignore')
            wf_block={'type':'web_fetch_tool_result','tool_use_id':'srvtoolu_3','content':{'type':'web_fetch_result','url':'https://example.test/fetch-one','retrieved_at':'2026-12-02T03:04:05Z','content':{'type':'document','title':'Fetch One','context':'fetched page context','citations':{'enabled':True},'source':{'type':'text','media_type':'text/plain','data':'fetched page body'}}}}
            wf_err_block={'type':'web_fetch_tool_result','tool_use_id':'srvtoolu_4','content':{'type':'web_fetch_tool_result_error','error_code':'url_not_accessible'}}
            wf_probe='web-fetch-probe' in raw.decode('utf-8','ignore')
            wf_err_probe='web-fetch-error-probe' in raw.decode('utf-8','ignore')
            ce_block={'type':'code_execution_tool_result','tool_use_id':'srvtoolu_6','content':{'type':'code_execution_result','stdout':'ce stdout','stderr':'ce warning','return_code':0,'content':[{'type':'code_execution_output','file_id':'file_ce1'}]}}
            ce_err_block={'type':'code_execution_tool_result','tool_use_id':'srvtoolu_7','content':{'type':'code_execution_tool_result_error','error_code':'execution_time_exceeded'}}
            ce_probe='code-execution-probe' in raw.decode('utf-8','ignore')
            ce_err_probe='code-execution-error-probe' in raw.decode('utf-8','ignore')
            ts_block={'type':'tool_search_tool_result','tool_use_id':'srvtoolu_12','content':{'type':'tool_search_tool_search_result','tool_references':[{'type':'tool_reference','tool_name':'get_weather'},{'type':'tool_reference','tool_name':'search_docs'}]}}
            ts_err_block={'type':'tool_search_tool_result','tool_use_id':'srvtoolu_13','content':{'type':'tool_search_tool_result_error','error_code':'tool_search_unavailable'}}
            ts_probe='tool-search-probe' in raw.decode('utf-8','ignore')
            ts_err_probe='tool-search-error-probe' in raw.decode('utf-8','ignore')
            adv_block={'type':'advisor_tool_result','tool_use_id':'srvtoolu_16','content':{'type':'advisor_result','text':'advise: split the work','stop_reason':'end_turn'}}
            adv_probe='advisor-probe' in raw.decode('utf-8','ignore')
            adv_err_block={'type':'advisor_tool_result','tool_use_id':'srvtoolu_18','content':{'type':'advisor_tool_result_error','error_code':'overloaded'}}
            adv_err_probe='advisor-error-probe' in raw.decode('utf-8','ignore')
            mem_probe='memory-result-probe' in raw.decode('utf-8','ignore')
            bash_probe='bash-result-probe' in raw.decode('utf-8','ignore')
            editor_probe='editor-result-probe' in raw.decode('utf-8','ignore')
            comp_probe='computer-result-probe' in raw.decode('utf-8','ignore')
            cts_probe='computer-toolset-probe' in raw.decode('utf-8','ignore')
            vr_block={'type':'video_read_call','id':'vr1','call_id':'call_vr1','status':'completed','execution':'client','video_id':'checkout','start_seconds':1,'end_seconds':3,'modalities':['frames','audio'],'frames':{'fps':2,'size':{'width':768,'height':432},'crop':{'x':0,'y':0,'width':1280,'height':720}},'compression':0.8}
            vr_out_block={'type':'video_read_call_output','id':'vro1','call_id':'call_vr1','execution':'client','status':'completed','output':{'frames':[{'timestamp_seconds':1.5,'image_url':'data:image/jpeg;base64,AAAA'}],'audio':{'start_seconds':1,'audio_url':'data:audio/wav;base64,BBBB'}}}
            vr_probe='video-read-probe' in raw.decode('utf-8','ignore')
            if req.get('stream'):
                evs=[('message_start',{'type':'message_start','message':{'id':'msg_a','model':'ant-model','usage':{'input_tokens':30,'output_tokens':0}}}),
                 ('content_block_delta',{'type':'content_block_delta','index':0,'delta':{'type':'thinking_delta','thinking':'ant think'}}),
                 ('content_block_delta',{'type':'content_block_delta','index':1,'delta':{'type':'text_delta','text':'ant hello'}}),
                 ('content_block_delta',{'type':'content_block_delta','index':1,'delta':{'type':'citations_delta','citation':{'type':'char_location','cited_text':'spec','document_index':0,'document_title':'Spec Doc','start_char_index':0,'end_char_index':4,'file_id':None}}}),
                 ('content_block_start',{'type':'content_block_start','index':2,'content_block':{'type':'tool_use','id':'toolu_a','name':'read','input':{}}}),
                 ('content_block_delta',{'type':'content_block_delta','index':2,'delta':{'type':'input_json_delta','partial_json':'{"path":"a.txt"}'}}),
                 ('message_delta',{'type':'message_delta','delta':{'stop_reason':'tool_use'},'usage':{'input_tokens':30,'output_tokens':8,'cache_read_input_tokens':5}}),
                 ('message_stop',{'type':'message_stop'})]
                if sr_probe:
                    evs.insert(5,('content_block_start',{'type':'content_block_start','index':3,'content_block':sr_block}))
                if ws_probe:
                    evs.insert(5,('content_block_start',{'type':'content_block_start','index':3,'content_block':ws_block}))
                if wf_probe:
                    evs.insert(5,('content_block_start',{'type':'content_block_start','index':3,'content_block':wf_block}))
                if ce_probe:
                    evs.insert(5,('content_block_start',{'type':'content_block_start','index':3,'content_block':ce_block}))
                if ts_probe:
                    evs.insert(5,('content_block_start',{'type':'content_block_start','index':3,'content_block':ts_block}))
                if adv_probe:
                    evs.insert(5,('content_block_start',{'type':'content_block_start','index':3,'content_block':adv_block}))
                if vr_probe:
                    evs.insert(5,('content_block_start',{'type':'content_block_start','index':3,'content_block':vr_block}))
                if mem_probe:
                    evs[4]=('content_block_start',{'type':'content_block_start','index':2,'content_block':{'type':'tool_use','id':'toolu_mem1','name':'memory','input':{}}})
                    evs[5]=('content_block_delta',{'type':'content_block_delta','index':2,'delta':{'type':'input_json_delta','partial_json':'{"command":"view","path":"/memor'}})
                    evs.insert(6,('content_block_delta',{'type':'content_block_delta','index':2,'delta':{'type':'input_json_delta','partial_json':'ies"}'}}))
                if bash_probe:
                    evs[4]=('content_block_start',{'type':'content_block_start','index':2,'content_block':{'type':'tool_use','id':'toolu_bash1','name':'bash','input':{}}})
                    evs[5]=('content_block_delta',{'type':'content_block_delta','index':2,'delta':{'type':'input_json_delta','partial_json':'{"command":"ls '}})
                    evs.insert(6,('content_block_delta',{'type':'content_block_delta','index':2,'delta':{'type':'input_json_delta','partial_json':'-la"}'}}))
                if editor_probe:
                    evs[4]=('content_block_start',{'type':'content_block_start','index':2,'content_block':{'type':'tool_use','id':'toolu_ed1','name':'str_replace_based_edit_tool','input':{}}})
                    evs[5]=('content_block_delta',{'type':'content_block_delta','index':2,'delta':{'type':'input_json_delta','partial_json':'{"command":"str_replace","path":"/tmp/x.txt","old_str":"ol'}})
                    evs.insert(6,('content_block_delta',{'type':'content_block_delta','index':2,'delta':{'type':'input_json_delta','partial_json':'d","new_str":"new"}'}}))
                if comp_probe:
                    evs[4]=('content_block_start',{'type':'content_block_start','index':2,'content_block':{'type':'tool_use','id':'toolu_comp1','name':'computer','input':{}}})
                    evs[5]=('content_block_delta',{'type':'content_block_delta','index':2,'delta':{'type':'input_json_delta','partial_json':'{"action":"left_click","coordinate":[10,'}})
                    evs.insert(6,('content_block_delta',{'type':'content_block_delta','index':2,'delta':{'type':'input_json_delta','partial_json':'20],"text":"shift"}'}}))
                if cts_probe:
                    evs[4]=('content_block_start',{'type':'content_block_start','index':2,'content_block':{'type':'tool_use','id':'toolu_cts1','name':'left_click','toolset_name':'computer','input':{}}})
                    evs[5]=('content_block_delta',{'type':'content_block_delta','index':2,'delta':{'type':'input_json_delta','partial_json':'{"coordinate":[10,'}})
                    evs.insert(6,('content_block_delta',{'type':'content_block_delta','index':2,'delta':{'type':'input_json_delta','partial_json':'20],"text":"shift"}'}}))
                    evs.insert(7,('content_block_stop',{'type':'content_block_stop','index':2}))
                if st_probe:
                    evs[5:5]=[('content_block_start',{'type':'content_block_start','index':3,'content_block':{'type':'server_tool_use','id':'srvtoolu_1','name':'web_search','input':{}}}),('content_block_delta',{'type':'content_block_delta','index':3,'delta':{'type':'input_json_delta','partial_json':'{"query":"ocaml docs","options":{"limit":3,'}}),('content_block_delta',{'type':'content_block_delta','index':3,'delta':{'type':'input_json_delta','partial_json':'"safe":true}}'}}),('content_block_stop',{'type':'content_block_stop','index':3})]
                body=(''.join('event: '+k+'\ndata: '+json.dumps(e)+'\n\n' for k,e in evs)).encode()
                self.send_response(200); self.send_header('Content-Type','text/event-stream'); self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body)
            else:
                content=[{'type':'thinking','thinking':'ant think','signature':'s'},{'type':'text','text':'ant hello','citations':[{'type':'char_location','cited_text':'spec','document_index':0,'document_title':'Spec Doc','start_char_index':0,'end_char_index':4,'file_id':None}]},{'type':'tool_use','id':'toolu_a','name':'read','input':{'path':'a.txt'}}]
                if sr_probe: content.insert(2,sr_block)
                if ws_probe: content.insert(2,ws_block)
                if ws_err_probe: content.insert(2,ws_err_block)
                if st_probe: content.insert(2,st_block)
                if wf_probe: content.insert(2,wf_block)
                if wf_err_probe: content.insert(2,wf_err_block)
                if ce_probe: content.insert(2,ce_block)
                if ce_err_probe: content.insert(2,ce_err_block)
                if ts_probe: content.insert(2,ts_block)
                if ts_err_probe: content.insert(2,ts_err_block)
                if adv_probe: content.insert(2,adv_block)
                if vr_probe: content.insert(2,vr_block)
                if adv_err_probe: content.insert(2,adv_err_block)
                if mem_probe: content[2]={'type':'tool_use','id':'toolu_mem1','name':'memory','input':{'command':'view','path':'/memories'}}
                if bash_probe: content[2]={'type':'tool_use','id':'toolu_bash1','name':'bash','input':{'command':'ls -la'}}
                if editor_probe: content[2]={'type':'tool_use','id':'toolu_ed1','name':'str_replace_based_edit_tool','input':{'command':'str_replace','path':'/tmp/x.txt','old_str':'old','new_str':'new'}}
                if comp_probe: content[2]={'type':'tool_use','id':'toolu_comp1','name':'computer','input':{'action':'left_click','coordinate':[10,20],'text':'shift'}}
                if cts_probe: content[2]={'type':'tool_use','id':'toolu_cts1','name':'left_click','toolset_name':'computer','input':{'coordinate':[10,20],'text':'shift'}}
                resp={'id':'msg_a','type':'message','role':'assistant','model':'ant-model','content':content,'stop_reason':'tool_use','usage':{'input_tokens':30,'output_tokens':8,'cache_read_input_tokens':5,'cache_creation_input_tokens':1}}
                if 'safeguards' in req: resp['safeguard_results']=[{'type':'auto_mode','verdict':'allow','probe':'sg1'}]
                body=json.dumps(resp).encode()
                self.reply(200,body)
        elif self.path.startswith('/xpgem'):
            req=json.loads(raw or b'{}')
            open(%S,'w').write(json.dumps({'path':self.path,'req':req}))
            gem_src={'startIndex':0,'endIndex':9,'uri':'https://example.test/gem-spec','title':'Gem Spec','license':'CC-BY','publicationDate':{'year':2024,'month':5,'day':6}}
            gem_src2={'startIndex':10,'endIndex':14,'uri':'https://example.test/gem-two','title':'Gem Two'}
            raw_text=raw.decode('utf-8','ignore')
            vr_block={'type':'video_read_call','id':'vr1','call_id':'call_vr1','status':'completed','execution':'client','video_id':'checkout','start_seconds':1,'end_seconds':3,'modalities':['frames','audio'],'frames':{'fps':2,'size':{'width':768,'height':432}},'compression':0.8}
            vr_probe='video-read-probe' in raw_text
            if 'streamGenerateContent' in self.path:
                cand1={'content':{'parts':[{'text':'gem think','thought':True},{'text':'gem hello'}]+([vr_block] if vr_probe else [])}}
                cand2={'content':{'parts':[{'functionCall':{'id':'call_g','name':'read','args':{'path':'g.txt'}}}]},'finishReason':'STOP'}
                if 'tsig-stream-probe' in raw_text:
                    cand1['content']['parts'][0]['thoughtSignature']='c2lnLXN0cmVhbS10aG91Z2h0'
                    cand2={'content':{'parts':[{'functionCall':{'id':'call_gs','name':'read','args':{'path':'s.txt'}},'thoughtSignature':'c2lnLXN0cmVhbQ=='}]},'finishReason':'STOP'}
                if 'cite-probe' in raw_text:
                    cand1['citationMetadata']={'citationSources':[gem_src]}
                    cand2['citationMetadata']={'citationSources':[gem_src,gem_src2]}
                elif 'cite-empty' in raw_text:
                    cand2['citationMetadata']={'citationSources':[]}
                chunks=[{'modelVersion':'gem-model','candidates':[cand1]},
                 {'modelVersion':'gem-model','candidates':[cand2],'usageMetadata':{'promptTokenCount':20,'candidatesTokenCount':6,'cachedContentTokenCount':4}}]
                body=(''.join('data: '+json.dumps(c)+'\n\n' for c in chunks)).encode()
                self.send_response(200); self.send_header('Content-Type','text/event-stream'); self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body)
            else:
                cand={'content':{'parts':[{'text':'gem think','thought':True},{'text':'gem hello'}]+([vr_block] if vr_probe else [])+[{'functionCall':{'id':'call_g','name':'read','args':{'path':'g.txt'}}}]},'finishReason':'STOP'}
                if 'tsig-probe' in raw_text:
                    cand['content']['parts'][0]['thoughtSignature']='c2lnLXRob3VnaHQ='
                    cand['content']['parts'][-1]['thoughtSignature']='c2lnLWZ1bmM='
                if 'cite-probe' in raw_text:
                    cand['citationMetadata']={'citationSources':[gem_src,gem_src2]}
                elif 'cite-empty' in raw_text:
                    cand['citationMetadata']={'citationSources':[]}
                elif 'cite-bare' in raw_text:
                    cand['citationMetadata']={'citationSources':[{'uri':'https://example.test/bare'},{'startIndex':2,'endIndex':5},{},'junk',42]}
                elif 'cite-nometa' in raw_text:
                    cand['citationMetadata']={}
                body=json.dumps({'modelVersion':'gem-model','candidates':[cand],'usageMetadata':{'promptTokenCount':20,'candidatesTokenCount':6,'cachedContentTokenCount':4}}).encode()
                self.reply(200,body)

        elif self.path.startswith('/a2ccite'):
            req=json.loads(raw or b'{}')
            cite=[{'type':'char_location','cited_text':'spec','document_index':0,'document_title':'Spec Doc','start_char_index':0,'end_char_index':4,'file_id':None},{'type':'url_citation','url':'https://example.test/spec','title':'Spec Doc','start_index':0,'end_index':4}]
            sr_cite={'type':'search_result_location','cited_text':'found spec','source':'https://example.test/search-spec','title':'Search Spec','search_result_index':0,'start_block_index':0,'end_block_index':1}
            sr_block={'type':'search_result','source':'https://example.test/search-spec','title':'Search Spec','content':[{'type':'text','text':'found spec','citations':[sr_cite]}]}
            sr_probe='search-result-probe' in raw.decode('utf-8','ignore')
            ws_block={'type':'web_search_tool_result','tool_use_id':'srvtoolu_1','content':[{'type':'web_search_result','url':'https://example.test/web-one','title':'Web One','encrypted_content':'enc-web-1','page_age':'2026-12-01'},{'type':'web_search_result','url':'https://example.test/web-two','title':'Web Two','encrypted_content':'enc-web-2','page_age':None}]}
            ws_probe='web-search-probe' in raw.decode('utf-8','ignore')
            st_block={'type':'server_tool_use','id':'srvtoolu_1','name':'web_search','input':{'query':'ocaml docs','options':{'limit':3,'safe':True}}}
            st_probe='server-tool-probe' in raw.decode('utf-8','ignore')
            wf_block={'type':'web_fetch_tool_result','tool_use_id':'srvtoolu_3','content':{'type':'web_fetch_result','url':'https://example.test/fetch-one','retrieved_at':'2026-12-02T03:04:05Z','content':{'type':'document','title':'Fetch One','context':'fetched page context','citations':{'enabled':True},'source':{'type':'text','media_type':'text/plain','data':'fetched page body'}}}}
            wf_probe='web-fetch-probe' in raw.decode('utf-8','ignore')
            ce_block={'type':'code_execution_tool_result','tool_use_id':'srvtoolu_6','content':{'type':'code_execution_result','stdout':'ce stdout','stderr':'ce warning','return_code':0,'content':[{'type':'code_execution_output','file_id':'file_ce1'}]}}
            ce_probe='code-execution-probe' in raw.decode('utf-8','ignore')
            ts_block={'type':'tool_search_tool_result','tool_use_id':'srvtoolu_12','content':{'type':'tool_search_tool_search_result','tool_references':[{'type':'tool_reference','tool_name':'get_weather'},{'type':'tool_reference','tool_name':'search_docs'}]}}
            ts_probe='tool-search-probe' in raw.decode('utf-8','ignore')
            adv_block={'type':'advisor_tool_result','tool_use_id':'srvtoolu_16','content':{'type':'advisor_result','text':'advise: split the work','stop_reason':'end_turn'}}
            adv_probe='advisor-probe' in raw.decode('utf-8','ignore')
            vr_block={'type':'video_read_call','id':'vr1','call_id':'call_vr1','status':'completed','execution':'client','video_id':'checkout','start_seconds':1,'end_seconds':3,'modalities':['frames','audio'],'frames':{'fps':2,'size':{'width':768,'height':432},'crop':{'x':0,'y':0,'width':1280,'height':720}},'compression':0.8}
            vr_out_block={'type':'video_read_call_output','id':'vro1','call_id':'call_vr1','execution':'client','status':'completed','output':{'frames':[{'timestamp_seconds':1.5,'image_url':'data:image/jpeg;base64,AAAA'}],'audio':{'start_seconds':1,'audio_url':'data:audio/wav;base64,BBBB'}}}
            vr_probe='video-read-probe' in raw.decode('utf-8','ignore')
            if req.get('stream'):
                chunks=[
                 {'model':'chat-model','choices':[{'index':0,'delta':{'content':'cite hello'},'finish_reason':None}]},
                 {'model':'chat-model','choices':[{'index':0,'delta':({'content':[vr_block]} if vr_probe else ({'content':[st_block]} if st_probe else ({'content':[adv_block]} if adv_probe else ({'content':[ts_block]} if ts_probe else ({'content':[ce_block]} if ce_probe else ({'content':[wf_block]} if wf_probe else ({'content':[ws_block]} if ws_probe else ({'content':[sr_block]} if sr_probe else {'annotations':cite})))))))),'finish_reason':'stop'}]},
                 {'model':'chat-model','choices':[],'usage':{'prompt_tokens':10,'completion_tokens':3}}]
                body=(''.join('data: '+json.dumps(c)+'\n\n' for c in chunks)+'data: [DONE]\n\n').encode()
                self.send_response(200)
                self.send_header('Content-Type','text/event-stream')
                self.send_header('Content-Length',str(len(body)))
                self.end_headers()
                self.wfile.write(body); self.wfile.flush()
            else:
                message={'role':'assistant','content':([{'type':'text','text':'cite hello'},vr_block] if vr_probe else ([{'type':'text','text':'cite hello'},st_block] if st_probe else ([{'type':'text','text':'cite hello'},adv_block] if adv_probe else ([{'type':'text','text':'cite hello'},ts_block] if ts_probe else ([{'type':'text','text':'cite hello'},ce_block] if ce_probe else ([{'type':'text','text':'cite hello'},wf_block] if wf_probe else ([{'type':'text','text':'cite hello'},ws_block] if ws_probe else ([{'type':'text','text':'cite hello'},sr_block] if sr_probe else 'cite hello')))))))),'annotations':([] if (sr_probe or ws_probe or st_probe or wf_probe or ce_probe or ts_probe or adv_probe or vr_probe) else cite)}
                body=json.dumps({'id':'chatc','model':'chat-model','choices':[{'index':0,'message':message,'finish_reason':'stop'}],'usage':{'prompt_tokens':10,'completion_tokens':3}}).encode()
                self.reply(200,body)
        elif self.path.startswith('/a2cchat'):
            req=json.loads(raw or b'{}')
            open(%S,'w').write(json.dumps({'path':self.path,'req':req}))
            mem_probe='memory-result-probe' in raw.decode('utf-8','ignore')
            bash_probe='bash-result-probe' in raw.decode('utf-8','ignore')
            editor_probe='editor-result-probe' in raw.decode('utf-8','ignore')
            comp_probe='computer-result-probe' in raw.decode('utf-8','ignore')
            cts_probe='computer-toolset-probe' in raw.decode('utf-8','ignore')
            if req.get('stream'):
                chunks=[
                 {'model':'chat-model','choices':[{'index':0,'delta':{'reasoning_content':'think '},'finish_reason':None}]},
                 {'model':'chat-model','choices':[{'index':0,'delta':{'reasoning':'more','content':'Hel'},'finish_reason':None}]},
                 {'model':'chat-model','choices':[{'index':0,'delta':{'content':'lo'},'finish_reason':None}]},
                 {'model':'chat-model','choices':[{'index':0,'delta':{'tool_calls':[{'index':0,'id':'call_9','type':'function','function':{'name':('str_replace_based_edit_tool' if editor_probe else ('bash' if bash_probe else ('memory' if mem_probe else 'read'))),'arguments':('{"command":"create","path":"/tmp/y.txt","file_' if editor_probe else ('{"command":"pw' if bash_probe else ('{"command":"create","path":"/memories/notes.txt","file_' if mem_probe else '{"path":')))}}]},'finish_reason':None}]},
                 {'model':'chat-model','choices':[{'index':0,'delta':{'tool_calls':[{'index':0,'function':{'arguments':('text":"editor body"}' if editor_probe else ('d"}' if bash_probe else ('text":"remember this"}' if mem_probe else '"y.txt"}')))}}]},'finish_reason':'tool_calls'}]},
                 {'model':'chat-model','choices':[],'usage':{'prompt_tokens':50,'completion_tokens':7,'prompt_tokens_details':{'cached_tokens':11,'cache_write_tokens':3}}}]
                if comp_probe:
                    chunks[3]={'model':'chat-model','choices':[{'index':0,'delta':{'tool_calls':[{'index':0,'id':'call_9','type':'function','function':{'name':'computer','arguments':'{\"action\":\"screenshot\"}'}}]},'finish_reason':None}]}
                    chunks[4]={'model':'chat-model','choices':[{'index':0,'delta':{'tool_calls':[{'index':0,'function':{'arguments':''}}]},'finish_reason':'tool_calls'}]}
                if cts_probe:
                    chunks[3]={'model':'chat-model','choices':[{'index':0,'delta':{'tool_calls':[{'index':0,'id':'call_9','type':'function','function':{'name':'computer_toolset','arguments':'{\"action\":\"key\",\"text\":\"Return\",\"repeat\":3}'}}]},'finish_reason':None}]}
                    chunks[4]={'model':'chat-model','choices':[{'index':0,'delta':{'tool_calls':[{'index':0,'function':{'arguments':''}}]},'finish_reason':'tool_calls'}]}
                body=(''.join('data: '+json.dumps(c)+'\n\n' for c in chunks)+'data: [DONE]\n\n').encode()
                self.send_response(200)
                self.send_header('Content-Type','text/event-stream')
                self.send_header('Content-Length',str(len(body)))
                self.end_headers()
                for i in range(0,len(body),7):
                    self.wfile.write(body[i:i+7]); self.wfile.flush()
            else:
                body=json.dumps({'id':'chat1','model':'chat-model','choices':[{'index':0,'message':{'role':'assistant','reasoning_content':'thinking hard','content':'hello text','tool_calls':[{'id':'call_1','type':'function','function':{'name':('str_replace_based_edit_tool' if editor_probe else ('bash' if bash_probe else ('memory' if mem_probe else 'read'))),'arguments':('{"command":"create","path":"/tmp/y.txt","file_text":"editor body"}' if editor_probe else ('{"command":"pwd"}' if bash_probe else ('{"command":"create","path":"/memories/notes.txt","file_text":"remember this"}' if mem_probe else '{"path": "x.txt"}')))}}]},'finish_reason':'tool_calls'}],'usage':{'prompt_tokens':100,'completion_tokens':20,'prompt_tokens_details':{'cached_tokens':30,'cache_write_tokens':5}}}).encode()
                if comp_probe:
                    body=json.dumps({'id':'chat1','model':'chat-model','choices':[{'index':0,'message':{'role':'assistant','content':'hello text','tool_calls':[{'id':'call_1','type':'function','function':{'name':'computer','arguments':'{\"action\":\"screenshot\"}'}}]},'finish_reason':'tool_calls'}],'usage':{'prompt_tokens':100,'completion_tokens':20}}).encode()
                if cts_probe:
                    body=json.dumps({'id':'chat1','model':'chat-model','choices':[{'index':0,'message':{'role':'assistant','content':'hello text','tool_calls':[{'id':'call_1','type':'function','function':{'name':'computer_toolset','arguments':'{\"action\":\"key\",\"text\":\"Return\",\"repeat\":3}'}}]},'finish_reason':'tool_calls'}],'usage':{'prompt_tokens':100,'completion_tokens':20}}).encode()
                self.reply(200,body)
        elif self.path.startswith('/a2cerr'):
            self.reply(400,b'{"error":{"message":"chat boom","code":"bad_chat"}}')
        elif self.path.startswith('/a2cserr'):
            ev1=json.dumps({'choices':[{'index':0,'delta':{'content':'partial'},'finish_reason':None}]})
            ev2=json.dumps({'error':{'message':'stream boom'}})
            body=('data: '+ev1+'\n\ndata: '+ev2+'\n\ndata: [DONE]\n\n').encode()
            self.send_response(200); self.send_header('Content-Type','text/event-stream'); self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body)
        elif self.path.startswith('/a2ctrunc'):
            ev=json.dumps({'choices':[{'index':0,'delta':{'tool_calls':[{'index':0,'id':'call_t','type':'function','function':{'name':'read','arguments':'{"path":'}}]},'finish_reason':None}]})
            body=('data: '+ev+'\n\n').encode()
            self.send_response(200); self.send_header('Content-Type','text/event-stream'); self.send_header('Content-Length',str(len(body))); self.end_headers(); self.wfile.write(body)
        elif self.path.startswith('/a2cempty'):
            body=json.dumps({'model':'chat-model','choices':[{'index':0,'message':{'role':'assistant','content':''},'finish_reason':'length'}],'usage':{'prompt_tokens':1,'completion_tokens':2}}).encode()
            self.reply(200,body)
        elif self.path=='/v1/messages':
            body=json.dumps({'path':self.path,'x-api-key':self.headers.get('x-api-key'),'anthropic-version':self.headers.get('anthropic-version')}).encode()
            self.reply(200,body)
        elif self.path.startswith('/echo'):
            body=json.dumps({'path':self.path,'cookie':self.headers.get('Cookie'),'auth':self.headers.get('Authorization'),'goog':self.headers.get('x-goog-api-key')}).encode()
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
       counter counter (counter ^ "-xp") (counter ^ "-xp")
       (counter ^ "-xp") (counter ^ "-a2c") (counter ^ "-async")
       (counter ^ "-poll") (counter ^ "-poll")
       (counter ^ "-async") upstream_port);
  let group id base extra =
    Printf.sprintf
      {|{"id":"%s","name":"%s","kind":"text","status":"enabled","baseUrl":"http://127.0.0.1:%d%s","groupRatio":2,"quotaUsd":null,"usedQuotaUsd":0,"priority":0,"weight":1,"keyMode":"single","models":["m1"],"responseProtocol":"openai","authType":"bearer","credentialMode":"group","keys":["sk-test"],"commandBlacklistEnabled":true,"commandBlacklist":["dropme"],"networkAllowlist":["*.example.com"]%s}|}
      id id upstream_port base extra
  in
  let store =
    Printf.sprintf
      {|{"providers":[{"id":"relay","name":"relay","baseUrl":"http://127.0.0.1:%d/good","apiKey":"sk-test","quotaUsd":null,"usedQuotaUsd":0,"modelRates":[{"model":"m1","inputUsdPerMillion":2,"cachedInputUsdPerMillion":0,"cacheWriteUsdPerMillion":0,"outputUsdPerMillion":2}],"capabilityCatalog":{"data":[{"model_name":"catm","supported_endpoint_types":["openai"]},{"model_name":"catbad","supported_endpoint_types":["anthropic"]}]},"groups":[%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s]},{"id":"gemprov","name":"gemprov","baseUrl":"http://127.0.0.1:%d/gemnative/v1","apiKey":"sk-native","quotaUsd":null,"usedQuotaUsd":0,"image":{"generations":true,"edits":false,"defaultModel":"gemini-3-pro-image-preview","protocols":["geminiGenerateContent"],"defaultProtocol":"geminiGenerateContent"},"groups":[{"id":"gemnative","name":"gemnative","kind":"image","status":"enabled","groupRatio":1,"quotaUsd":null,"usedQuotaUsd":0,"priority":0,"weight":1,"keyMode":"single","models":["gemini-3-pro-image-preview"],"responseProtocol":"gemini","authType":"inherit","credentialMode":"group","keys":["sk-native"]}]},{"id":"oaiprov","name":"oaiprov","baseUrl":"http://127.0.0.1:%d/echo","apiKey":"sk-oai","quotaUsd":null,"usedQuotaUsd":0,"image":{"generations":true,"edits":true,"defaultModel":"gemini-3-pro-image-preview","protocols":["openaiImages","openaiImageEdits"],"defaultProtocol":"openaiImages"},"groups":[{"id":"oaiimg","name":"oaiimg","kind":"image","status":"enabled","groupRatio":1,"quotaUsd":null,"usedQuotaUsd":0,"priority":0,"weight":1,"keyMode":"single","models":["gemini-3-pro-image-preview"],"responseProtocol":"openai","authType":"bearer","credentialMode":"group","keys":["sk-oai"]}]},{"id":"asyncprov","name":"asyncprov","baseUrl":"http://127.0.0.1:%d/echo","apiKey":"sk-oai","quotaUsd":null,"usedQuotaUsd":0,"image":{"generations":true,"edits":true,"defaultModel":"nano_banana_2","protocols":["openaiImages"],"defaultProtocol":"openaiImages"},"groups":[{"id":"oainano","name":"oainano","kind":"image","status":"enabled","groupRatio":1,"quotaUsd":null,"usedQuotaUsd":0,"priority":0,"weight":1,"keyMode":"single","models":["nano_banana_2"],"responseProtocol":"openai","authType":"bearer","credentialMode":"group","keys":["sk-oai"]}]},{"id":"deepprov","name":"deepprov","baseUrl":"http://127.0.0.1:%d/asyncvid","apiKey":"sk-async","quotaUsd":null,"usedQuotaUsd":0,"image":{"generations":true,"edits":false,"defaultModel":"img-async-x","protocols":["deepkeyAsyncVideos"],"defaultProtocol":"deepkeyAsyncVideos"},"groups":[{"id":"deepimg","name":"deepimg","kind":"image","status":"enabled","groupRatio":1,"quotaUsd":null,"usedQuotaUsd":0,"priority":0,"weight":1,"keyMode":"single","models":["img-async-x"],"responseProtocol":"openai","authType":"bearer","credentialMode":"group","keys":["sk-async"]}]}]}|}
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
      (group "pair1" "/pairing" {|,"responseProtocol":"openai-response"|})
      (group "customjson1" "/customjson" {|,"responseProtocol":"openai-response"|})
      (group "customsse1" "/customsse" {|,"responseProtocol":"openai-response"|})
      (group "nsfwd1" "/nsfwd" {|,"responseProtocol":"openai-response"|})
      (group "nsraw1" "/nsraw" {|,"responseProtocol":"openai-response"|})
      (group "nsjson1" "/nsjson" {|,"responseProtocol":"openai-response"|})
      (group "nssse1" "/nssse" {|,"responseProtocol":"openai-response"|})
      (group "nserr1" "/nserr" {|,"responseProtocol":"openai-response"|})
      (group "erru" "/errusage" "")
      (group "bl1" "/good"
         {|,"networkAllowlist":["*.example.com","example.com/api/"]|})
      (group "bl2" "/good" {|,"networkAllowlist":[" * "]|})
      (group "bl3" "/good"
         {|,"networkAllowlist":["example.com/api/"]|})
      (group "trunc1" "/truncsse" {|,"responseProtocol":"openai-response"|})
      (group "fin1" "/finsse" {|,"responseProtocol":"openai-response"|})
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
      (group "a2c1" "/a2cchat" "")
      (group "a2cerr1" "/a2cerr" "")
      (group "a2cserr1" "/a2cserr" "")
      (group "a2ctrunc1" "/a2ctrunc" "")
      (group "a2cempty1" "/a2cempty" "")
      (group "ant1" "/nsraw" {|,"responseProtocol":"anthropic"|})
      (group "a2cadvsrc" "/echo"
         {|,"advancedModelMapping":[{"requestModel":"m1","targetGroupId":"a2c1","targetModel":"m1","enabled":true}]|})
      (group "a2cauto" "/a2cchat/v1"
         {|,"responseProtocol":"anthropic","responseProtocolMode":"model_auto","supportedEndpointTypes":["openai"]|})
      (group "a2ccat" "/a2cchat"
         {|,"models":["m1","catm","catbad"]|})
      (group "a2covr" "/echo"
         {|,"endpointPathOverride":"/custom/messages"|})
      (group "xpresp1" "/xpresp"
         {|,"responseProtocol":"openai-response","models":["m1","claude-x"]|})
      (group "xpant1" "/xpant" {|,"responseProtocol":"anthropic"|})
      (group "xpgem1" "/xpgem" {|,"responseProtocol":"gemini"|})
      (group "xpchatresp" "/xpresp"
         {|,"responseProtocol":"openai-response"|})
      (group "a2ccite1" "/a2ccite" "")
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
  (* usage/auto-ban store writes land after the response
     body reaches curl; poll instead of racing them *)
  let wait_until predicate =
    let rec go tries =
      if predicate () || tries <= 0 then ()
      else begin
        Unix.sleepf 0.05;
        go (tries - 1)
      end
    in
    go 100
  in
  let wait_store_stable () =
    let rec go tries =
      let first = read_file store_path in
      Unix.sleepf 0.1;
      if read_file store_path = first || tries <= 0 then ()
      else go (tries - 1)
    in
    go 50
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
     wait_until (fun () -> log_lines () <> []);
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
     wait_until (fun () ->
         contains (read_file store_path) "auto-ban");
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
     wait_store_stable ();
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
     wait_store_stable ();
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
     wait_store_stable ();
     let before = read_file store_path in
     ignore (post "erru");
     wait_store_stable ();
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
     check "models created"
       (contains reply "\"created\":1686935000");
     (* agy derives maxMessageTokens from the catalog entry;
        bare entries read as 0 and it refuses to run *)
     check "models positive token metadata"
       (contains reply "\"maxMessageTokens\":272000"
        && contains reply "\"context_window\":272000"
        && contains reply "\"contextWindow\":272000"
        && contains reply "\"maxTokens\":272000"
        && contains reply "\"max_input_tokens\":256000"
        && contains reply "\"maxInputTokens\":256000"
        && contains reply "\"maxOutputTokens\":16000"
        && contains reply "\"max_output_tokens\":16000");
     (* single-model + Code Assist fixture shapes agy may
        read instead of discovery: all positive *)
     let reply =
       curl
         (Printf.sprintf
            "http://127.0.0.1:%d/cxu/relay/good/v1/models/m1"
            gateway_port)
     in
     check "single model positive"
       (contains reply "\"id\":\"m1\""
        && contains reply "\"maxMessageTokens\":272000");
     let reply =
       curl
         (Printf.sprintf
            "-X POST --data-binary '{}' \
             http://127.0.0.1:%d/cxu/relay/good/v1internal:fetchAvailableModels"
            gateway_port)
     in
     check "code assist models fixture positive"
       (contains reply "\"defaultAgentModelId\""
        && contains reply "\"maxTokens\":1048576"
        && contains reply "\"maxOutputTokens\":65536"
        && contains reply "\"maxMessageTokens\":1048576");
     check "code assist quotaInfo shape"
       (contains reply "\"remainingFraction\":1"
        && contains reply "\"isExhausted\":false"
        && contains reply "\"resetTime\":\"20");
     let reply =
       curl
         (Printf.sprintf
            "-X POST --data-binary '{}' \
             http://127.0.0.1:%d/cxu/relay/good/v1internal:loadCodeAssist"
            gateway_port)
     in
     check "loadCodeAssist tier shape"
       (contains reply "\"currentTier\""
        && contains reply "\"allowedTiers\""
        && contains reply "\"isDefault\":true"
        && contains reply
             "\"userDefinedCloudaicompanionProject\":false"
        && contains reply "\"ineligibleTiers\":[]"
        && contains reply
             "\"cloudaicompanionProject\":\"cxu-relay\"");
     let reply =
       curl
         (Printf.sprintf
            "-X POST --data-binary '{}' \
             http://127.0.0.1:%d/cxu/relay/good/v1internal:onboardUser"
            gateway_port)
     in
     check "onboardUser operation done"
       (contains reply "\"done\":true"
        && contains reply "\"cloudaicompanionProject\""
        && contains reply "\"free-tier\"");
     let status =
       curl
         (Printf.sprintf
            "-o /dev/null -w '%%{http_code}' \
             http://127.0.0.1:%d/cxu/relay/good/v1internal:fetchAvailableModels"
            gateway_port)
     in
     (* agy /swarm summarization: internal model names must
        exist in the catalog with a usable budget and map to
        the active relay model at inference; maxTokens is the
        context total (agy/Gemini semantics), so the
        summarization budget maxTokens-maxOutputTokens-prompt
        stays positive *)
     ignore
       (run_capture
          (Printf.sprintf
             "python3 -c %s %s"
             (Filename.quote
                "import json,sys; p=sys.argv[1]; d=json.load(open(p)); d['gateway']={'enabled':True,'token':'test-token'}; json.dump(d,open(p,'w'))")
             (Filename.quote store_path)));
     let reply =
       curl
         (Printf.sprintf
            "-H 'Authorization: Bearer test-token' \
             http://127.0.0.1:%d/api/relay-gateway/relay/good/v1/models"
            gateway_port)
     in
     check "agy internal alias catalog"
       (contains reply "\"id\":\"gemini-2.5-flash-lite\""
        && contains reply "\"mapped_to\":\"m1\""
        && contains reply "\"id\":\"claude-opus-4-5-thinking\"");
     let reply =
       curl
         (Printf.sprintf
            "-X POST -H 'Authorization: Bearer test-token' --data-binary '{}' \
             http://127.0.0.1:%d/api/relay-gateway/relay/good/v1internal:fetchAvailableModels"
            gateway_port)
     in
     check "agy internal alias code assist"
       (contains reply "\"gemini-2.5-flash-lite\""
        && contains reply "\"maxInputTokens\":983040");
     let reply =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             -H 'Authorization: Bearer test-token' \
             --data-binary %s \
             http://127.0.0.1:%d/api/relay-gateway/relay/nsraw1/v1/responses"
            (Filename.quote
               {|{"model":"gemini-2.5-flash-lite","input":"summarize"}|})
            gateway_port)
     in
     check "agy internal model maps to relay model"
       (contains reply "\"model\":\"m1\"");
     (* follow-current route: bare relay on exports
        @current/@current; switching the active group via
        recent selection retargets catalog+inference with
        no off/on (user 2026-12-28 bound-dead report) *)
     ignore
       (run_capture
          ("mkdir -p "
          ^ Filename.quote (home ^ "/.local/state/opencode")));
     write_file
       (home ^ "/.local/state/opencode/model.json")
       "{\"recent\":[{\"providerID\":\"cxu-5-relay-good\",\"modelID\":\"m1\"}]}\n";
     let reply =
       curl
         (Printf.sprintf
            "-H 'Authorization: Bearer test-token' \
             http://127.0.0.1:%d/api/relay-gateway/@current/@current/v1/models"
            gateway_port)
     in
     check ("follow route catalog group A: " ^ reply)
       (contains reply "\"id\":\"m1\""
        && not (contains reply "unpriced"));
     write_file
       (home ^ "/.local/state/opencode/model.json")
       "{\"recent\":[{\"providerID\":\"cxu-5-relay-polling1\",\"modelID\":\"unpriced\"}]}\n";
     let reply =
       curl
         (Printf.sprintf
            "-H 'Authorization: Bearer test-token' \
             http://127.0.0.1:%d/api/relay-gateway/@current/@current/v1/models"
            gateway_port)
     in
     check "follow route catalog group B after switch"
       (contains reply "\"id\":\"unpriced\"");
     ignore
       (run_capture
          (Printf.sprintf
             "python3 -c %s %s"
             (Filename.quote
                "import json,sys; p=sys.argv[1]; d=json.load(open(p)); d.pop('gateway',None); json.dump(d,open(p,'w'))")
             (Filename.quote store_path)));
     check "GET code assist 405" (status = "405");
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
     (* original gateway has no 405: wrong method on an
        original route is 404 only-accepts (see route-shape
        block below) *)
     check "GET chat 404 only-accepts" (status = "404");
     let status =
       curl
         (Printf.sprintf
            "-o /dev/null -w '%%{http_code}' -X POST \
             --data-binary '{}' \
             http://127.0.0.1:%d/cxu/relay/good/v1/models"
            gateway_port)
     in
     check "POST models 404 only-accepts" (status = "404");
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
     (* route-shape parity (original handleRelayGatewayRequest
        + normalizeRelayGatewayParts): double version folds,
        exact segment counts, trailing slash folds, wrong
        method/unknown is 404 only-accepts, POST with a known
        endpoint suffix but wrong segments is 404 malformed;
        ococ-extra routes keep 405 + Allow *)
     let only_accepts =
       "Relay gateway only accepts GET /v1/models or POST \
        /v1/messages, /v1/responses, /v1/responses/compact, \
        /v1/chat/completions, /v1/jev/evaluate"
     in
     let route_status meth path =
       curl
         (Printf.sprintf
            "-o /dev/null -w '%%{http_code}' -X %s %s \
             http://127.0.0.1:%d%s"
            meth
            (if meth = "POST" then
               "-H 'Content-Type: application/json' \
                --data-binary '{\"model\":\"m1\",\"messages\":[]}'"
             else "")
            gateway_port path)
     in
     let route_body meth path =
       curl
         (Printf.sprintf
            "-X %s %s http://127.0.0.1:%d%s" meth
            (if meth = "POST" then
               "-H 'Content-Type: application/json' \
                --data-binary '{\"model\":\"m1\",\"messages\":[]}'"
             else "")
            gateway_port path)
     in
     check "double v1 models folds"
       (route_status "GET" "/cxu/relay/good/v1/v1/models"
        = "200");
     check "v2/v1 models folds"
       (route_status "GET" "/cxu/relay/good/v2/v1/models"
        = "200");
     check "double v1 chat folds upstream path"
       (contains
          (route_body "POST"
             "/cxu/relay/echo1/v1/v1/chat/completions")
          "/echo/v1/chat/completions");
     check "v1/chat/v1/completions folds"
       (contains
          (route_body "POST"
             "/cxu/relay/echo1/v1/chat/v1/completions")
          "/echo/v1/chat/completions");
     check "missing version chat defaults v1"
       (contains
          (route_body "POST" "/cxu/relay/echo1/chat/completions")
          "/echo/v1/chat/completions");
     check "trailing slash chat folds"
       (route_status "POST"
          "/cxu/relay/good/v1/chat/completions/"
        = "200");
     check "extra prefix segment malformed"
       (route_status "POST"
          "/cxu/relay/good/v1/extra/chat/completions"
        = "404"
        && contains
             (route_body "POST"
                "/cxu/relay/good/v1/extra/chat/completions")
             "Malformed relay gateway path");
     check "chat/messages cross malformed"
       (contains
          (route_body "POST" "/cxu/relay/good/v1/chat/messages")
          "Malformed relay gateway path");
     check "extra suffix segment only-accepts"
       (contains
          (route_body "POST"
             "/cxu/relay/good/v1/chat/completions/extra")
          only_accepts);
     check "models extra segments only-accepts"
       (contains
          (route_body "GET" "/cxu/relay/good/v1/models/a/b")
          only_accepts);
     check "GET chat only-accepts body"
       (contains
          (route_body "GET" "/cxu/relay/good/v1/chat/completions")
          only_accepts);
     check "HEAD models only-accepts"
       (route_status "HEAD" "/cxu/relay/good/v1/models"
        = "404");
     check "unknown POST only-accepts"
       (contains
          (route_body "POST" "/cxu/relay/good/v1/unknown")
          only_accepts);
     check "extra route wrong method keeps 405"
       (route_status "GET" "/cxu/relay/good/v1/embeddings"
        = "405");
     check "single model wrong method keeps 405"
       (route_status "POST" "/cxu/relay/good/v1/models/m1"
        = "405");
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
     check "chat to responses translated"
       (contains reply "chat.completion");
     let reply =
       post_chat_ns "nsjson1"
         {|{"model":"m1","messages":[],"tools":[{"type":"namespace","name":"alpha","tools":[{"type":"function","name":"read"}]},{"type":"namespace","name":"beta","tools":[{"type":"function","name":"read"}]}]}|}
     in
     check "chat to responses translated 2"
       (contains reply "chat.completion");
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
     (* Anthropic Messages inbound -> OpenAI Chat upstream
        (canonical slice): request translation, response and
        stream translation back, error passthrough, and the
        advanced-mapping / model_auto / catalog gates *)
     let post_messages group_name body =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/%s/v1/messages"
            (Filename.quote body) gateway_port group_name)
     in
     let post_messages_i group_name body =
       curl
         (Printf.sprintf
            "-i -X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/%s/v1/messages"
            (Filename.quote body) gateway_port group_name)
     in
     let a2c_capture () = read_file (counter ^ "-a2c") in
     let count_occurrences haystack needle =
       let rec count index acc =
         if index + String.length needle > String.length haystack
         then acc
         else if
           String.sub haystack index (String.length needle)
           = needle
         then count (index + 1) (acc + 1)
         else count (index + 1) acc
       in
       count 0 0
     in
     let reply =
       post_messages "a2c1"
         {|{"model":"m1","max_tokens":1234,"temperature":0.5,"top_p":0.9,"system":[{"type":"text","text":"sys one"},{"type":"text","text":"sys two","cache_control":{"type":"ephemeral"}}],"thinking":{"type":"enabled","budget_tokens":4096},"messages":[{"role":"user","content":[{"type":"text","text":"look"},{"type":"image","source":{"type":"base64","media_type":"image/png","data":"AAA"}},{"type":"image","source":{"type":"url","url":"https://img.example/x.png"}}]},{"role":"assistant","content":[{"type":"thinking","thinking":"prior thought"},{"type":"text","text":"calling"},{"type":"tool_use","id":"toolu_1","name":"read","input":{"path":"a.txt"}},{"type":"tool_use","id":"toolu_2","name":"read","input":{"path":"b.txt"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_1","content":[{"type":"text","text":"file body"},{"type":"image","source":{"type":"base64","media_type":"image/jpeg","data":"BBB"}}]}]},{"role":"user","content":"next question"}],"tools":[{"name":"read","description":"Read file","input_schema":{"type":"object","properties":{"path":{"type":"string"}}}},{"name":"read","description":"duplicate","input_schema":{"type":"object"}},{"name":"write","description":"Write file","input_schema":{"type":"object"}}],"tool_choice":{"type":"tool","name":"read"}}|}
     in
     let captured = a2c_capture () in
     check "a2c upstream chat endpoint"
       (contains captured
          {|"path": "/a2cchat/v1/chat/completions"|});
     check "a2c system joined with cache block"
       (contains captured {|sys one\n\nsys two|}
        && contains captured
             {|"cache_control": {"type": "ephemeral"}|});
     check "a2c images base64 and url"
       (contains captured "data:image/png;base64,AAA"
        && contains captured "https://img.example/x.png");
     check "a2c thinking and text merged"
       (contains captured {|prior thought\ncalling|});
     check "a2c tool_use history"
       (contains captured {|"tool_call_id": "toolu_1"|}
        && contains captured "a.txt"
        && contains captured "file body"
        && contains captured "[Image attached]"
        && contains captured "data:image/jpeg;base64,BBB");
     check "a2c unanswered call synthetic result"
       (contains captured
          "[No result was returned for this tool call");
     check "a2c tools deduped by name"
       (count_occurrences captured {|"name": "read"|} = 4
        && contains captured "Read file"
        && not (contains captured "duplicate"));
     check "a2c tool choice function"
       (contains captured
          {|"tool_choice": {"type": "function", "function": {"name": "read"}}|});
     check "a2c effort from thinking budget"
       (contains captured {|"reasoning_effort": "high"|});
     check "a2c sampling fields"
       (contains captured {|"max_tokens": 1234|}
        && contains captured {|"temperature": 0.5|}
        && contains captured {|"top_p": 0.9|}
        && contains captured {|"stream": false|}
        && not (contains captured "stream_options"));
     check "a2c response anthropic shape"
       (contains reply {|"type":"message"|}
        && contains reply {|"model":"chat-model"|}
        && contains reply {|"id":"msg_|});
     check "a2c response thinking signature relay"
       (contains reply {|"type":"thinking"|}
        && contains reply "thinking hard"
        && contains reply {|"signature":"relay"|});
     check "a2c response text and tool_use"
       (contains reply "hello text"
        && contains reply {|"type":"tool_use"|}
        && contains reply {|"id":"call_1"|}
        && contains reply {|"input":{"path":"x.txt"}|}
        && contains reply {|"stop_reason":"tool_use"|});
     check "a2c response usage and cache"
       (contains reply {|"input_tokens":100|}
        && contains reply {|"output_tokens":20|}
        && contains reply {|"cache_read_input_tokens":30|}
        && contains reply {|"cache_creation_input_tokens":5|});
     wait_until (fun () ->
         List.exists
           (fun line -> contains line {|"inputTokens":100|})
           (log_lines ()));
     check "a2c usage logged from raw chat body"
       (List.exists
          (fun line -> contains line {|"inputTokens":100|})
          (log_lines ()));
     (* stream translation *)
     let reply =
       post_messages "a2c1"
         {|{"model":"m1","max_tokens":100,"stream":true,"output_config":{"effort":"max"},"system":"sys","messages":[{"role":"user","content":"hi"}],"tools":[{"name":"read","description":"Read","input_schema":{"type":"object"}}]}|}
     in
     let captured = a2c_capture () in
     check "a2c stream request flags"
       (contains captured {|"stream": true|}
        && contains captured
             {|"stream_options": {"include_usage": true}|}
        && contains captured {|"reasoning_effort": "xhigh"|});
     check "a2c stream message_start"
       (contains reply "event: message_start"
        && contains reply {|"model":"m1"|}
        && not (contains reply "chat-model")
        && not (contains reply "[DONE]"));
     check "a2c stream thinking and text deltas"
       (contains reply {|"type":"thinking_delta"|}
        && contains reply {|"thinking":"think "|}
        && contains reply {|"thinking":"more"|}
        && contains reply {|"type":"text_delta"|}
        && contains reply {|"text":"Hel"|}
        && contains reply {|"text":"lo"|});
     check "a2c stream tool block at end"
       (contains reply {|"type":"tool_use"|}
        && contains reply {|"id":"call_9"|}
        && contains reply {|"type":"input_json_delta"|}
        && contains reply
             {|"partial_json":"{\"path\":\"y.txt\"}"|});
     check "a2c stream message delta usage cache stop"
       (contains reply "event: message_delta"
        && contains reply {|"stop_reason":"tool_use"|}
        && contains reply {|"input_tokens":50|}
        && contains reply {|"output_tokens":7|}
        && contains reply {|"cache_read_input_tokens":11|}
        && contains reply {|"cache_creation_input_tokens":3|}
        && contains reply "event: message_stop");
     (* upstream HTTP error passes through unchanged *)
     let reply =
       post_messages_i "a2cerr1"
         {|{"model":"m1","max_tokens":10,"messages":[{"role":"user","content":"hi"}]}|}
     in
     check "a2c error status and body passthrough"
       (contains reply "400"
        && contains reply
             {|{"error":{"message":"chat boom","code":"bad_chat"}}|}
        && not (contains reply {|"type":"message"|}));
     (* upstream stream error chunk becomes an error event *)
     let reply =
       post_messages "a2cserr1"
         {|{"model":"m1","max_tokens":10,"stream":true,"messages":[{"role":"user","content":"hi"}]}|}
     in
     check "a2c stream error event"
       (contains reply {|"text":"partial"|}
        && contains reply "event: error"
        && contains reply "stream boom"
        && not (contains reply "message_stop"));
     (* truncated tool arguments: incomplete-arguments error
        instead of a clean translated close *)
     let reply =
       post_messages "a2ctrunc1"
         {|{"model":"m1","max_tokens":10,"stream":true,"messages":[{"role":"user","content":"hi"}]}|}
     in
     check "a2c truncated tool arguments error event"
       (contains reply "event: message_start"
        && contains reply "incomplete_function_call_arguments"
        && not (contains reply "message_stop"));
     (* length finish maps to max_tokens, empty content *)
     let reply =
       post_messages "a2cempty1"
         {|{"model":"m1","max_tokens":10,"messages":[{"role":"user","content":"  "}]}|}
     in
     check "a2c length stop reason"
       (contains reply {|"stop_reason":"max_tokens"|}
        && contains reply {|"content":[]|});
     (* same-protocol anthropic passthrough byte-identical *)
     let plain_body =
       {|{ "model" : "m1", "max_tokens" : 10, "messages" : [ {"role":"user","content":"hi"} ] }|}
     in
     check "anthropic same-protocol byte-identical"
       (post_messages "ant1" plain_body = plain_body);
     (* advanced mapping across protocols allowed for this
        pair; adaptive thinking maps to medium effort *)
     let reply =
       post_messages "a2cadvsrc"
         {|{"model":"m1","max_tokens":10,"thinking":{"type":"adaptive"},"messages":[{"role":"user","content":"hi"}]}|}
     in
     check "a2c advanced mapping allowed"
       (contains reply "hello text"
        && contains (a2c_capture ())
             {|"reasoning_effort": "medium"|});
     (* model_auto resolving to openai allowed for this pair *)
     let reply =
       post_messages "a2cauto"
         {|{"model":"m1","max_tokens":10,"messages":[{"role":"user","content":"hi"}]}|}
     in
     check "a2c model_auto allowed"
       (contains reply "hello text"
        && contains (a2c_capture ())
             {|"path": "/a2cchat/v1/chat/completions"|});
     (* catalog check is target-based when translating *)
     let reply =
       post_messages "a2ccat"
         {|{"model":"catm","max_tokens":10,"messages":[]}|}
     in
     check "a2c catalog target supported"
       (contains reply "hello text"
        && contains (a2c_capture ()) "(empty request)");
     let reply =
       post_messages_i "a2ccat"
         {|{"model":"catbad","max_tokens":10,"messages":[]}|}
     in
     check "a2c catalog target unsupported refused"
       (contains reply "400"
        && contains reply
             "does not support group protocol openai");
     (* endpoint override disables translation *)
     let reply =
       post_messages "a2covr"
         {|{"model":"m1","max_tokens":10,"messages":[{"role":"user","content":"hi"}]}|}
     in
     check "a2c endpoint override passthrough"
       (contains reply "/echo/custom/messages"
        && not (contains reply "chat/completions"));
     (* generic canonical matrix: anthropic -> responses
        (the Claude Code screenshot pair), responses/chat
        inbound, gemini outbound, chat downgrade, Claude
        model native *)
     let xp_capture () = read_file (counter ^ "-xp") in
     let post_path group_name path body =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/%s%s"
            (Filename.quote body) gateway_port group_name path)
     in
     let reply =
       post_messages "xpresp1"
         {|{"model":"m1","max_tokens":99,"system":"sys","thinking":{"type":"enabled","budget_tokens":4096},"messages":[{"role":"user","content":"hi"},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_1","name":"read","input":{"path":"a.txt"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_1","content":"body"}]}],"tools":[{"name":"read","description":"Read","input_schema":{"type":"object"}}]}|}
     in
     let captured = xp_capture () in
     check "xp anthropic->responses endpoint+shape"
       (contains captured {|"path": "/xpresp/v1/responses"|}
        && contains captured {|"instructions": "sys"|}
        && contains captured {|"type": "function_call"|}
        && contains captured {|"type": "function_call_output"|}
        && contains captured {|"effort": "high"|}
        && contains captured {|"max_output_tokens": 99|});
     check "xp anthropic->responses reply anthropic shape"
       (contains reply "resp hello"
        && contains reply "resp think"
        && contains reply {|"type":"tool_use"|}
        && contains reply {|"id":"call_r"|}
        && contains reply {|"input_tokens":40|}
        && contains reply {|"cache_read_input_tokens":10|}
        && contains reply {|"stop_reason":"tool_use"|});
     let reply =
       post_messages "xpresp1"
         {|{"model":"m1","max_tokens":99,"stream":true,"messages":[{"role":"user","content":"hi"}],"tools":[{"name":"read","description":"Read","input_schema":{"type":"object"}}]}|}
     in
     check "xp anthropic->responses stream"
       (contains reply "event: message_start"
        && contains reply {|"thinking":"think "|}
        && contains reply {|"text":"Hel"|}
        && contains reply {|"id":"call_r"|}
        && contains reply
             {|"partial_json":"{\"path\":\"z.txt\"}"|}
        && contains reply {|"input_tokens":40|}
        && contains reply "event: message_stop"
        && not (contains reply "response.output_text"));
     (* claude-named model stays native anthropic on a
        responses group *)
     let reply =
       post_messages "xpresp1"
         {|{"model":"claude-x","max_tokens":10,"messages":[{"role":"user","content":"hi"}]}|}
     in
     check "xp claude model native anthropic"
       (contains reply "native claude"
        && contains (xp_capture ()) {|"path": "/xpresp/v1/messages"|}
        && contains (xp_capture ()) {|"xkey": "sk-test"|});
     (* anthropic -> gemini *)
     let reply =
       post_messages "xpgem1"
         {|{"model":"m1","max_tokens":50,"system":"sys","messages":[{"role":"user","content":"hi"}],"tools":[{"name":"read","description":"Read","input_schema":{"type":"object"}}]}|}
     in
     check "xp anthropic->gemini"
       (contains (xp_capture ())
          "/xpgem/v1beta/models/m1:generateContent"
        && contains (xp_capture ()) "systemInstruction"
        && contains (xp_capture ()) "functionDeclarations"
        && contains reply "gem hello"
        && contains reply {|"id":"call_g"|}
        && contains reply {|"input_tokens":20|});
     let reply =
       post_messages "xpgem1"
         {|{"model":"m1","max_tokens":50,"stream":true,"messages":[{"role":"user","content":"hi"}]}|}
     in
     check "xp anthropic->gemini stream"
       (contains (xp_capture ()) "streamGenerateContent"
        && contains reply {|"text":"gem hello"|}
        && contains reply "event: message_stop");
     (* responses inbound -> chat / anthropic / gemini *)
     let reply =
       post_path "a2c1" "/v1/responses"
         {|{"model":"m1","instructions":"sys","input":[{"role":"user","content":[{"type":"input_text","text":"hi"}]}],"tools":[{"type":"function","name":"read","description":"Read","parameters":{"type":"object"}}]}|}
     in
     check "xp responses->chat"
       (contains reply {|"object":"response"|}
        && contains reply "hello text"
        && contains reply {|"type":"function_call"|}
        && contains reply {|"input_tokens":100|});
     let reply =
       post_path "xpant1" "/v1/responses"
         {|{"model":"m1","stream":true,"input":"hi","tools":[{"type":"function","name":"read","parameters":{"type":"object"}}]}|}
     in
     check "xp responses->anthropic stream"
       (contains (xp_capture ()) {|"path": "/xpant/v1/messages"|}
        && contains reply "response.output_text.delta"
        && contains reply "ant hello"
        && contains reply "response.completed"
        && contains reply "toolu_a");
     let reply =
       post_path "xpgem1" "/v1/responses"
         {|{"model":"m1","input":"hi"}|}
     in
     check "xp responses->gemini"
       (contains reply "gem hello"
        && contains reply {|"type":"function_call"|});
     (* chat inbound -> anthropic / gemini, and responses
        group downgrades to chat upstream *)
     let reply =
       post_path "xpant1" "/v1/chat/completions"
         {|{"model":"m1","messages":[{"role":"system","content":"sys"},{"role":"user","content":"hi"}],"tools":[{"type":"function","function":{"name":"read","description":"Read","parameters":{"type":"object"}}}]}|}
     in
     check "xp chat->anthropic"
       (contains (xp_capture ()) {|"system": "sys"|}
        && contains reply {|"object":"chat.completion"|}
        && contains reply "ant hello"
        && contains reply {|"finish_reason":"tool_calls"|});
     let reply =
       post_path "xpgem1" "/v1/chat/completions"
         {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"hi"}]}|}
     in
     check "xp chat->gemini stream"
       (contains reply "chat.completion.chunk"
        && contains reply "gem hello"
        && contains reply "[DONE]");
     (* Gemini thoughtSignature registry: a functionCall /
        thought part signature from the Gemini upstream is
        lost on the anthropic/chat/responses wire, so the
        gateway registers it and restores it verbatim on
        the next turn's Gemini emit (Gemini 400s without
        it); wrong id+args never borrows a signature and
        an unregistered call never gains a fabricated one *)
     let reply =
       post_messages "xpgem1"
         {|{"model":"m1","max_tokens":50,"messages":[{"role":"user","content":"tsig-probe read it"}],"tools":[{"name":"read","description":"Read","input_schema":{"type":"object"}}]}|}
     in
     check "xp gemini tsig turn1 tool_use"
       (contains reply {|"id":"call_g"|});
     let _reply =
       post_messages "xpgem1"
         {|{"model":"m1","max_tokens":50,"messages":[{"role":"user","content":"read it"},{"role":"assistant","content":[{"type":"thinking","thinking":"gem think","signature":"relay"},{"type":"tool_use","id":"call_g","name":"read","input":{"path":"g.txt"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"call_g","content":"body"}]}],"tools":[{"name":"read","description":"Read","input_schema":{"type":"object"}}]}|}
     in
     check "xp gemini tsig restored anthropic history"
       (contains (xp_capture ()) {|"thoughtSignature": "c2lnLWZ1bmM="|}
        && contains (xp_capture ())
             {|"thoughtSignature": "c2lnLXRob3VnaHQ="|}
        && contains (xp_capture ()) {|"thought": true|});
     let _reply =
       post_path "xpgem1" "/v1/chat/completions"
         {|{"model":"m1","messages":[{"role":"user","content":"read it"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_g","type":"function","function":{"name":"read","arguments":"{\"path\":\"g.txt\"}"}}]},{"role":"tool","tool_call_id":"call_g","content":"body"}]}|}
     in
     check "xp gemini tsig restored chat history"
       (contains (xp_capture ()) {|"thoughtSignature": "c2lnLWZ1bmM="|});
     let _reply =
       post_path "xpgem1" "/v1/responses"
         {|{"model":"m1","input":[{"role":"user","content":[{"type":"input_text","text":"read it"}]},{"type":"function_call","call_id":"call_g","name":"read","arguments":"{\"path\":\"g.txt\"}"},{"type":"function_call_output","call_id":"call_g","output":"body"}]}|}
     in
     check "xp gemini tsig restored responses history"
       (contains (xp_capture ()) {|"thoughtSignature": "c2lnLWZ1bmM="|});
     (* name+args fallback when the client rewrote the id *)
     let _reply =
       post_messages "xpgem1"
         {|{"model":"m1","max_tokens":50,"messages":[{"role":"user","content":"read it"},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_rewritten","name":"read","input":{"path":"g.txt"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_rewritten","content":"body"}]}]}|}
     in
     check "xp gemini tsig name+args fallback"
       (contains (xp_capture ()) {|"thoughtSignature": "c2lnLWZ1bmM="|});
     (* negative: wrong id and different args borrows nothing *)
     let _reply =
       post_messages "xpgem1"
         {|{"model":"m1","max_tokens":50,"messages":[{"role":"user","content":"read other"},{"role":"assistant","content":[{"type":"tool_use","id":"call_nope","name":"read","input":{"path":"other.txt"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"call_nope","content":"body"}]}]}|}
     in
     check "xp gemini tsig wrong id+args no borrow"
       (not (contains (xp_capture ()) "thoughtSignature"));
     (* negative: never-registered call gains no signature *)
     let _reply =
       post_messages "xpgem1"
         {|{"model":"m1","max_tokens":50,"messages":[{"role":"user","content":"write it"},{"role":"assistant","content":[{"type":"tool_use","id":"call_fresh","name":"write","input":{"path":"new.txt"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"call_fresh","content":"ok"}]}]}|}
     in
     check "xp gemini tsig unregistered not fabricated"
       (not (contains (xp_capture ()) "thoughtSignature"));
     (* streamed Gemini upstream registers too *)
     let reply =
       post_messages "xpgem1"
         {|{"model":"m1","max_tokens":50,"stream":true,"messages":[{"role":"user","content":"tsig-stream-probe read it"}]}|}
     in
     check "xp gemini tsig stream turn1 tool_use"
       (contains reply {|"id":"call_gs"|});
     let _reply =
       post_messages "xpgem1"
         {|{"model":"m1","max_tokens":50,"messages":[{"role":"user","content":"read it"},{"role":"assistant","content":[{"type":"tool_use","id":"call_gs","name":"read","input":{"path":"s.txt"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"call_gs","content":"body"}]}]}|}
     in
     check "xp gemini tsig restored after stream"
       (contains (xp_capture ())
          {|"thoughtSignature": "c2lnLXN0cmVhbQ=="|});
     (* gemini inbound carrying its own signature passes
        through verbatim and is registered for a later
        cross-protocol turn *)
     let _reply =
       post_path "xpgem1" "/v1beta/models/m1:generateContent"
         {|{"contents":[{"role":"user","parts":[{"text":"read it"}]},{"role":"model","parts":[{"functionCall":{"id":"call_gem","name":"read","args":{"path":"gem.txt"}},"thoughtSignature":"c2lnLWdlbWluaQ=="}]},{"role":"user","parts":[{"functionResponse":{"name":"read","response":{"output":"body"}}}]}]}|}
     in
     check "xp gemini inbound tsig passthrough"
       (contains (xp_capture ()) {|"thoughtSignature": "c2lnLWdlbWluaQ=="|});
     let _reply =
       post_messages "xpgem1"
         {|{"model":"m1","max_tokens":50,"messages":[{"role":"user","content":"read it"},{"role":"assistant","content":[{"type":"tool_use","id":"call_gem","name":"read","input":{"path":"gem.txt"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"call_gem","content":"body"}]}]}|}
     in
     check "xp gemini inbound tsig registered"
       (contains (xp_capture ())
          {|"thoughtSignature": "c2lnLWdlbWluaQ=="|});
     let reply =
       post_path "xpchatresp" "/v1/chat/completions"
         {|{"model":"m1","messages":[{"role":"user","content":"hi"}]}|}
     in
     check "xp chat->responses translated"
       (contains (xp_capture ())
          {|"path": "/xpresp/v1/responses"|}
        && contains reply "resp hello");
     (* tool-result images survive cross-protocol emit:
        responses function_call_output image -> anthropic
        tool_result image block, and -> chat follow-up user
        image_url message *)
     let reply =
       post_path "xpant1" "/v1/responses"
         {|{"model":"m1","input":[{"type":"function_call","call_id":"call_img","name":"read","arguments":"{}"},{"type":"function_call_output","call_id":"call_img","output":[{"type":"input_text","text":"shot"},{"type":"input_image","image_url":"data:image/png;base64,aGVsbG8="}]}]}|}
     in
     check "xp tool image -> anthropic tool_result"
       (contains (xp_capture ()) {|"type": "tool_result"|}
        && contains (xp_capture ())
             {|"media_type": "image/png"|}
        && contains (xp_capture ()) {|"data": "aGVsbG8="|}
        && contains reply "ant hello");
     let reply =
       post_path "a2c1" "/v1/responses"
         {|{"model":"m1","input":[{"type":"function_call","call_id":"call_img","name":"read","arguments":"{}"},{"type":"function_call_output","call_id":"call_img","output":[{"type":"input_text","text":"shot"},{"type":"input_image","image_url":"data:image/png;base64,aGVsbG8="}]}]}|}
     in
     check "xp tool image -> chat follow-up user"
       (contains (a2c_capture ()) {|"type": "image_url"|}
        && contains (a2c_capture ())
             "data:image/png;base64,aGVsbG8="
        && contains reply "hello text");
     (* document/PDF blocks survive cross-protocol emit:
        anthropic document -> chat file part, chat file ->
        anthropic document, responses input_file -> gemini
        inlineData, tool-result input_file -> anthropic
        tool_result document block *)
     let reply =
       post_path "a2c1" "/v1/messages"
         {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":[{"type":"text","text":"read this"},{"type":"document","source":{"type":"base64","media_type":"application/pdf","data":"JVBERi0="},"title":"spec.pdf"}]}]}|}
     in
     check "xp anthropic document -> chat file"
       (contains (a2c_capture ()) {|"type": "file"|}
        && contains (a2c_capture ()) {|"filename": "spec.pdf"|}
        && contains (a2c_capture ())
             "data:application/pdf;base64,JVBERi0="
        && contains reply "hello text");
     let reply =
       post_path "xpant1" "/v1/chat/completions"
         {|{"model":"m1","messages":[{"role":"user","content":[{"type":"text","text":"read"},{"type":"file","file":{"filename":"spec.pdf","file_data":"data:application/pdf;base64,JVBERi0="}}]}]}|}
     in
     check "xp chat file -> anthropic document"
       (contains (xp_capture ()) {|"type": "document"|}
        && contains (xp_capture ())
             {|"media_type": "application/pdf"|}
        && contains (xp_capture ()) {|"data": "JVBERi0="|}
        && contains (xp_capture ()) {|"title": "spec.pdf"|}
        && contains reply "ant hello");
     let reply =
       post_path "xpgem1" "/v1/responses"
         {|{"model":"m1","input":[{"role":"user","content":[{"type":"input_text","text":"read"},{"type":"input_file","filename":"spec.pdf","file_data":"data:application/pdf;base64,JVBERi0="}]}]}|}
     in
     check "xp responses input_file -> gemini inlineData"
       (contains (xp_capture ()) {|"mimeType": "application/pdf"|}
        && contains (xp_capture ()) {|"data": "JVBERi0="|}
        && contains reply "gem hello");
     let reply =
       post_path "xpant1" "/v1/responses"
         {|{"model":"m1","input":[{"type":"function_call","call_id":"call_doc","name":"read","arguments":"{}"},{"type":"function_call_output","call_id":"call_doc","output":[{"type":"input_text","text":"doc"},{"type":"input_file","filename":"spec.pdf","file_data":"data:application/pdf;base64,JVBERi0="}]}]}|}
     in
     check "xp tool document -> anthropic tool_result"
       (contains (xp_capture ()) {|"type": "tool_result"|}
        && contains (xp_capture ()) {|"type": "document"|}
        && contains (xp_capture ()) {|"data": "JVBERi0="|}
        && contains reply "ant hello");
     (* document context/citations/cache fidelity: context
       rides wires without a context field as a text part
       before the file, Anthropic emit restores the native
       context/citations/cache_control fields *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":[{"type":"document","source":{"type":"base64","media_type":"application/pdf","data":"JVBERi0="},"title":"spec.pdf","context":"Q3 filing, ignore appendix","citations":{"enabled":true},"cache_control":{"type":"ephemeral"}}]}]}|}
    in
    check "xp anthropic document context -> chat text"
      (contains (a2c_capture ()) "Q3 filing, ignore appendix"
       && contains (a2c_capture ()) {|"type": "file"|}
       && contains reply "hello text");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","input":[{"role":"user","content":[{"type":"input_file","filename":"spec.pdf","file_data":"data:application/pdf;base64,JVBERi0=","context":"Q3 filing, ignore appendix","citations":{"enabled":true},"cache_control":{"type":"ephemeral"}}]}]}|}
    in
    check "xp document context/citations -> anthropic fields"
      (contains (xp_capture ()) {|"type": "document"|}
       && contains (xp_capture ())
            {|"context": "Q3 filing, ignore appendix"|}
       && contains (xp_capture ()) {|"citations"|}
       && contains (xp_capture ()) {|"enabled": true|}
       && contains (xp_capture ()) {|"cache_control"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpgem1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":[{"type":"document","source":{"type":"base64","media_type":"application/pdf","data":"JVBERi0="},"title":"spec.pdf","context":"Q3 filing, ignore appendix"}]}]}|}
    in
    check "xp anthropic document context -> gemini text"
      (contains (xp_capture ()) "Q3 filing, ignore appendix"
       && contains (xp_capture ()) {|"mimeType": "application/pdf"|}
       && contains reply "gem hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":[{"type":"document","source":{"type":"text","media_type":"text/plain","data":"plain body"},"title":"notes.txt","context":"meeting notes"}]}]}|}
    in
    check "xp text document context kept"
      (contains (a2c_capture ()) "meeting notes"
       && contains (a2c_capture ()) "plain body"
       && contains reply "hello text");
    (* input_audio survives cross-protocol emit: chat ->
       responses input_audio, responses -> gemini inlineData,
       chat -> anthropic visible placeholder (no audio
       spelling), tool-result audio -> chat follow-up *)
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":[{"type":"text","text":"listen"},{"type":"input_audio","input_audio":{"data":"UklGRg==","format":"wav"}}]}]}|}
    in
    check "xp chat input_audio -> responses"
      (contains (xp_capture ()) {|"type": "input_audio"|}
       && contains (xp_capture ()) {|"data": "UklGRg=="|}
       && contains (xp_capture ()) {|"format": "wav"|}
       && contains reply "resp hello");
    let reply =
      post_path "xpgem1" "/v1/responses"
        {|{"model":"m1","input":[{"role":"user","content":[{"type":"input_text","text":"listen"},{"type":"input_audio","input_audio":{"data":"SUQzAw==","format":"mp3"}}]}]}|}
    in
    check "xp responses input_audio -> gemini inlineData"
      (contains (xp_capture ()) {|"mimeType": "audio/mp3"|}
       && contains (xp_capture ()) {|"data": "SUQzAw=="|}
       && contains reply "gem hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":[{"type":"text","text":"listen"},{"type":"input_audio","input_audio":{"data":"UklGRg==","format":"wav"}}]}]}|}
    in
    check "xp chat input_audio -> anthropic placeholder"
      (contains (xp_capture ()) "[Audio attached]"
       && not (contains (xp_capture ()) "input_audio")
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/responses"
        {|{"model":"m1","input":[{"type":"function_call","call_id":"call_aud","name":"rec","arguments":"{}"},{"type":"function_call_output","call_id":"call_aud","output":[{"type":"input_text","text":"clip"},{"type":"input_audio","input_audio":{"data":"UklGRg==","format":"wav"}}]}]}|}
    in
    check "xp tool audio -> chat follow-up user"
      (contains (a2c_capture ()) {|"type": "input_audio"|}
       && contains (a2c_capture ()) {|"data": "UklGRg=="|}
       && contains reply "hello text");
    (* video_url survives cross-protocol emit: chat ->
       gemini fileData, responses input_video -> chat
       video_url data URI, chat -> anthropic / responses
       visible placeholder (no video spelling), tool-result
       video -> chat follow-up *)
    let reply =
      post_path "xpgem1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":[{"type":"text","text":"watch"},{"type":"video_url","video_url":{"url":"https://example.test/clip.mp4"}}]}]}|}
    in
    check "xp chat video_url -> gemini fileData"
      (contains (xp_capture ()) {|"mimeType": "video/mp4"|}
       && contains (xp_capture ())
            {|"fileUri": "https://example.test/clip.mp4"|}
       && contains reply "gem hello");
    let reply =
      post_path "a2c1" "/v1/responses"
        {|{"model":"m1","input":[{"role":"user","content":[{"type":"input_text","text":"watch"},{"type":"input_video","input_video":{"data":"AAAA","format":"mp4"}}]}]}|}
    in
    check "xp responses input_video -> chat video_url"
      (contains (a2c_capture ()) {|"type": "video_url"|}
       && contains (a2c_capture ())
            "data:video/mp4;base64,AAAA"
       && contains reply "hello text");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":[{"type":"text","text":"watch"},{"type":"video_url","video_url":{"url":"https://example.test/clip.mp4"}}]}]}|}
    in
    check "xp chat video_url -> anthropic placeholder"
      (contains (xp_capture ())
         "[Video attached: https://example.test/clip.mp4]"
       && not (contains (xp_capture ()) "video_url")
       && contains reply "ant hello");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":[{"type":"text","text":"watch"},{"type":"video_url","video_url":{"url":"https://example.test/clip.mp4"}}]}]}|}
    in
    check "xp chat video_url -> responses placeholder"
      (contains (xp_capture ())
         "[Video attached: https://example.test/clip.mp4]"
       && not (contains (xp_capture ()) "video_url")
       && contains reply "resp hello");
    let reply =
      post_path "a2c1" "/v1/responses"
        {|{"model":"m1","input":[{"type":"function_call","call_id":"call_vid","name":"rec","arguments":"{}"},{"type":"function_call_output","call_id":"call_vid","output":[{"type":"input_text","text":"clip"},{"type":"video_url","video_url":{"url":"https://example.test/clip.mp4"}}]}]}|}
    in
    check "xp tool video -> chat follow-up user"
      (contains (a2c_capture ()) {|"type": "video_url"|}
       && contains (a2c_capture ())
            "https://example.test/clip.mp4"
       && contains reply "hello text");
    (* video processing metadata survives: chat video_url
       fps + videoMetadata clipping -> gemini videoMetadata
       sibling with the real avi mime, anthropic-compat
       video source media_type/fps -> gemini, responses
       input_video fps/offsets -> chat video_url fps +
       videoMetadata sibling, tool-result video metadata
       -> gemini, anthropic placeholder keeps cache_control;
       string fps and non-video media_type are not rewritten *)
    let reply =
      post_path "xpgem1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":[{"type":"text","text":"watch"},{"type":"video_url","video_url":{"url":"https://example.test/clip.avi?dl=1","fps":2.5},"videoMetadata":{"startOffset":"5s","endOffset":"9.5s"}}]}]}|}
    in
    check "xp chat video fps/clip -> gemini videoMetadata"
      (contains (xp_capture ()) {|"mimeType": "video/avi"|}
       && contains (xp_capture ()) {|"videoMetadata"|}
       && contains (xp_capture ()) {|"startOffset": "5s"|}
       && contains (xp_capture ()) {|"endOffset": "9.5s"|}
       && contains (xp_capture ()) {|"fps": 2.5|}
       && contains reply "gem hello");
    let reply =
      post_path "xpgem1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":[{"type":"video","source":{"type":"url","url":"https://example.test/watch?v=abc","media_type":"video/webm","fps":0.5}}]}]}|}
    in
    check "xp anthropic video source -> gemini mime/fps"
      (contains (xp_capture ()) {|"mimeType": "video/webm"|}
       && contains (xp_capture ()) {|"fps": 0.5|}
       && contains reply "gem hello");
    let reply =
      post_path "a2c1" "/v1/responses"
        {|{"model":"m1","input":[{"role":"user","content":[{"type":"input_text","text":"watch"},{"type":"input_video","input_video":{"data":"AAAA","format":"mp4","fps":4},"video_metadata":{"start_offset":"1s","end_offset":"3s"}}]}]}|}
    in
    check "xp responses video fps/clip -> chat restore"
      (contains (a2c_capture ()) {|"type": "video_url"|}
       && contains (a2c_capture ()) {|"fps": 4|}
       && contains (a2c_capture ()) {|"videoMetadata"|}
       && contains (a2c_capture ()) {|"startOffset": "1s"|}
       && contains (a2c_capture ()) {|"endOffset": "3s"|}
       && contains reply "hello text");
    let reply =
      post_path "xpgem1" "/v1/responses"
        {|{"model":"m1","input":[{"type":"function_call","call_id":"call_vid2","name":"rec","arguments":"{}"},{"type":"function_call_output","call_id":"call_vid2","output":[{"type":"input_text","text":"clip"},{"type":"video_url","video_url":{"url":"https://example.test/clip.mpeg","fps":1.5}}]}]}|}
    in
    check "xp tool video fps -> gemini videoMetadata"
      (contains (xp_capture ()) {|"mimeType": "video/mpeg"|}
       && contains (xp_capture ()) {|"fps": 1.5|}
       && contains reply "gem hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":[{"type":"video_url","video_url":{"url":"https://example.test/clip.mp4","fps":2.5},"cache_control":{"type":"ephemeral","ttl":"1h"}}]}]}|}
    in
    check "xp video placeholder keeps cache_control"
      (contains (xp_capture ())
         "[Video attached: https://example.test/clip.mp4]"
       && contains (xp_capture ()) {|"cache_control"|}
       && contains (xp_capture ()) {|"ttl": "1h"|}
       && not (contains (xp_capture ()) "videoMetadata")
       && contains reply "ant hello");
    let reply =
      post_path "xpgem1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":[{"type":"video_url","video_url":{"url":"https://example.test/clip.mp4?next=.mov","fps":"2.5","media_type":"image/png"}}]}]}|}
    in
    check "xp video string fps/non-video mime not rewritten"
      (contains (xp_capture ()) {|"mimeType": "video/mp4"|}
       && not (contains (xp_capture ()) "videoMetadata")
       && not (contains (xp_capture ()) "image/png")
       && contains reply "gem hello");
    (* refusal survives cross-protocol emit: chat assistant
       refusal -> responses refusal block, responses
       assistant refusal -> chat refusal block, chat ->
       anthropic / gemini visible text (no refusal
       spelling there) *)
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"do it"},{"role":"assistant","content":[{"type":"refusal","refusal":"I cannot help with that."}]},{"role":"user","content":"ok"}]}|}
    in
    check "xp chat refusal -> responses refusal"
      (contains (xp_capture ()) {|"type": "refusal"|}
       && contains (xp_capture ())
            {|"refusal": "I cannot help with that."|}
       && contains reply "resp hello");
    let reply =
      post_path "a2c1" "/v1/responses"
        {|{"model":"m1","input":[{"role":"user","content":[{"type":"input_text","text":"do it"}]},{"role":"assistant","content":[{"type":"refusal","refusal":"I cannot help with that."}]},{"role":"user","content":[{"type":"input_text","text":"ok"}]}]}|}
    in
    check "xp responses refusal -> chat refusal"
      (contains (a2c_capture ()) {|"type": "refusal"|}
       && contains (a2c_capture ())
            {|"refusal": "I cannot help with that."|}
       && contains reply "hello text");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"do it"},{"role":"assistant","content":[{"type":"refusal","refusal":"I cannot help with that."}]},{"role":"user","content":"ok"}]}|}
    in
    check "xp chat refusal -> anthropic text"
      (contains (xp_capture ()) "I cannot help with that."
       && not (contains (xp_capture ()) {|"type": "refusal"|})
       && contains reply "ant hello");
    let reply =
      post_path "xpgem1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"do it"},{"role":"assistant","content":[{"type":"refusal","refusal":"I cannot help with that."}]},{"role":"user","content":"ok"}]}|}
    in
    check "xp chat refusal -> gemini text"
      (contains (xp_capture ()) "I cannot help with that."
       && not (contains (xp_capture ()) {|"refusal"|})
       && contains reply "gem hello");
    (* text annotations/citations survive cross-protocol
       emit: responses output_text roundtrip, chat text
       part -> responses output_text annotations, responses
       -> chat text part annotations, chat -> anthropic /
       gemini visible citation text (no annotation spelling
       there), tool-result annotations stay visible, and an
       unannotated assistant turn keeps annotations: [] on
       responses with no annotations key on chat *)
    let annotation =
      {|{"type":"url_citation","url":"https://example.test/spec","title":"Spec Doc","start_index":0,"end_index":4}|}
    in
    let reply =
      post_path "xpchatresp" "/v1/responses"
        ({|{"model":"m1","input":[{"role":"user","content":[{"type":"input_text","text":"cite it"}]},{"role":"assistant","content":[{"type":"output_text","text":"see spec","annotations":[|}
        ^ annotation
        ^ {|]}]},{"role":"user","content":[{"type":"input_text","text":"ok"}]}]}|})
    in
    check "xp responses annotations roundtrip"
      (contains (xp_capture ()) {|"type": "output_text"|}
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ()) {|"type": "url_citation"|}
       && contains (xp_capture ())
            {|"url": "https://example.test/spec"|}
       && contains (xp_capture ()) {|"title": "Spec Doc"|}
       && contains reply "resp hello");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":"cite it"},{"role":"assistant","content":[{"type":"text","text":"see spec","annotations":[|}
        ^ annotation
        ^ {|]}]},{"role":"user","content":"ok"}]}|})
    in
    check "xp chat annotations -> responses output_text"
      (contains (xp_capture ()) {|"type": "output_text"|}
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ()) {|"type": "url_citation"|}
       && contains (xp_capture ())
            {|"url": "https://example.test/spec"|}
       && contains (xp_capture ()) {|"title": "Spec Doc"|}
       && contains (xp_capture ()) {|"start_index": 0|}
       && contains reply "resp hello");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"hi"},{"role":"assistant","content":"plain answer"},{"role":"user","content":"ok"}]}|}
    in
    check "xp unannotated -> responses annotations []"
      (contains (xp_capture ()) {|"annotations": []|}
       && contains reply "resp hello");
    let reply =
      post_path "a2c1" "/v1/responses"
        ({|{"model":"m1","input":[{"role":"user","content":[{"type":"input_text","text":"cite it"}]},{"role":"assistant","content":[{"type":"output_text","text":"see spec","annotations":[|}
        ^ annotation
        ^ {|]}]},{"role":"user","content":[{"type":"input_text","text":"ok"}]}]}|})
    in
    check "xp responses annotations -> chat text part"
      (contains (a2c_capture ()) {|"annotations": [|}
       && contains (a2c_capture ()) {|"type": "url_citation"|}
       && contains (a2c_capture ())
            {|"url": "https://example.test/spec"|}
       && contains (a2c_capture ()) {|"title": "Spec Doc"|}
       && contains reply "hello text");
    let reply =
      post_path "a2c1" "/v1/responses"
        {|{"model":"m1","input":[{"role":"user","content":[{"type":"input_text","text":"hi"}]},{"role":"assistant","content":[{"type":"output_text","text":"plain answer","annotations":[]}]},{"role":"user","content":[{"type":"input_text","text":"ok"}]}]}|}
    in
    check "xp unannotated -> chat no annotations key"
      (not (contains (a2c_capture ()) {|"annotations"|})
       && contains reply "hello text");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":"cite it"},{"role":"assistant","content":[{"type":"text","text":"see spec","annotations":[|}
        ^ annotation
        ^ {|]}]},{"role":"user","content":"ok"}]}|})
    in
    check "xp chat annotations -> anthropic visible citation"
      (contains (xp_capture ())
         "[Source: Spec Doc (https://example.test/spec)]"
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "ant hello");
    let reply =
      post_path "xpgem1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":"cite it"},{"role":"assistant","content":[{"type":"text","text":"see spec","annotations":[|}
        ^ annotation
        ^ {|]}]},{"role":"user","content":"ok"}]}|})
    in
    check "xp chat annotations -> gemini visible citation"
      (contains (xp_capture ())
         "[Source: Spec Doc (https://example.test/spec)]"
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "gem hello");
    let reply =
      post_path "a2c1" "/v1/responses"
        ({|{"model":"m1","input":[{"type":"function_call","call_id":"call_cite","name":"search","arguments":"{}"},{"type":"function_call_output","call_id":"call_cite","output":[{"type":"input_text","text":"found it","annotations":[|}
        ^ annotation
        ^ {|]}]}]}|})
    in
    check "xp tool-result annotations -> chat visible citation"
      (contains (a2c_capture ()) "found it"
       && contains (a2c_capture ())
            "[Source: Spec Doc (https://example.test/spec)]"
       && contains reply "hello text");
    (* Anthropic native citations: text-block citations
       array parses verbatim into canonical annotations,
       restores natively on the Anthropic emit, rides
       Chat/Responses annotations, and reads out as a
       visible source line on Gemini; mixed native +
       url_citation keeps both spellings *)
    let native_citation =
      {|{"type":"char_location","cited_text":"spec","document_index":0,"document_title":"Spec Doc","start_char_index":0,"end_char_index":4,"file_id":null}|}
    in
    let web_citation =
      {|{"type":"web_search_result_location","cited_text":"web spec","encrypted_index":"enc123","title":"Web Spec","url":"https://example.test/web"}|}
    in
    let anthropic_cited =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"cite it"},{"role":"assistant","content":[{"type":"text","text":"see spec","citations":[|}
      ^ native_citation ^ "," ^ web_citation
      ^ {|]}]},{"role":"user","content":"ok"}]}|}
    in
    let reply = post_path "a2c1" "/v1/messages" anthropic_cited in
    check "xp anthropic citations -> chat annotations verbatim"
      (contains (a2c_capture ()) {|"annotations": [|}
       && contains (a2c_capture ())
            {|"type": "char_location"|}
       && contains (a2c_capture ())
            {|"document_title": "Spec Doc"|}
       && contains (a2c_capture ()) {|"cited_text": "spec"|}
       && contains (a2c_capture ())
            {|"start_char_index": 0|}
       && contains (a2c_capture ())
            {|"type": "web_search_result_location"|}
       && contains (a2c_capture ())
            {|"encrypted_index": "enc123"|}
       && not (contains (a2c_capture ()) {|"citations":|})
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_cited
    in
    check "xp anthropic citations -> responses annotations"
      (contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ())
            {|"type": "char_location"|}
       && contains (xp_capture ())
            {|"document_title": "Spec Doc"|}
       && contains (xp_capture ())
            {|"encrypted_index": "enc123"|}
       && contains reply "resp hello");
    let reply = post_path "xpgem1" "/v1/messages" anthropic_cited in
    check "xp anthropic citations -> gemini visible citation"
      (contains (xp_capture ()) "[Source: Spec Doc]"
       && contains (xp_capture ())
            "[Source: Web Spec (https://example.test/web)]"
       && not (contains (xp_capture ()) {|"citations"|})
       && not (contains (xp_capture ()) "encrypted_index")
       && contains reply "gem hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":"cite it"},{"role":"assistant","content":[{"type":"text","text":"see spec","annotations":[|}
        ^ native_citation ^ "," ^ web_citation ^ ","
        ^ annotation
        ^ {|]}]},{"role":"user","content":"ok"}]}|})
    in
    check "xp mixed citations -> anthropic native + visible"
      (contains (xp_capture ()) {|"citations": [|}
       && contains (xp_capture ())
            {|"type": "char_location"|}
       && contains (xp_capture ())
            {|"document_title": "Spec Doc"|}
       && contains (xp_capture ()) {|"cited_text": "spec"|}
       && contains (xp_capture ()) {|"end_char_index": 4|}
       && contains (xp_capture ())
            {|"type": "web_search_result_location"|}
       && contains (xp_capture ())
            {|"encrypted_index": "enc123"|}
       && contains (xp_capture ())
            "[Source: Spec Doc (https://example.test/spec)]"
       && not (contains (xp_capture ()) {|"annotations"|})
       && not (contains (xp_capture ()) {|"url_citation"|})
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","input":[{"role":"user","content":[{"type":"input_text","text":"cite it"}]},{"role":"assistant","content":[{"type":"output_text","text":"see spec","annotations":[|}
        ^ native_citation
        ^ {|]}]},{"role":"user","content":[{"type":"input_text","text":"ok"}]}]}|})
    in
    check "xp responses native citation -> anthropic citations"
      (contains (xp_capture ()) {|"citations": [|}
       && contains (xp_capture ())
            {|"type": "char_location"|}
       && contains (xp_capture ())
            {|"document_title": "Spec Doc"|}
       && not (contains (xp_capture ()) "[Source:")
       && contains reply "ant hello");
    let reply = post_path "xpant1" "/v1/messages" anthropic_cited in
    check "xp anthropic citations same-protocol passthrough"
      (contains (xp_capture ()) {|"citations": [|}
       && contains (xp_capture ())
            {|"document_title": "Spec Doc"|}
       && contains (xp_capture ())
            {|"encrypted_index": "enc123"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"hi"},{"role":"assistant","content":"plain answer"},{"role":"user","content":"ok"}]}|}
    in
    check "xp unannotated -> anthropic no citations key"
      (not (contains (xp_capture ()) {|"citations"|})
       && contains reply "ant hello");
    (* tool-result citations: native shape restores on the
       Anthropic tool_result text block; the Chat tool wire
       is text-only, so it reads out as a visible line *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":"search"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_cite","type":"function","function":{"name":"search","arguments":"{}"}}]},{"role":"tool","tool_call_id":"call_cite","content":[{"type":"text","text":"found it","annotations":[|}
        ^ native_citation ^ "," ^ annotation
        ^ {|]}]}]}|})
    in
    check "xp tool-result citations -> anthropic native"
      (contains (xp_capture ()) {|"type": "tool_result"|}
       && contains (xp_capture ()) {|"citations": [|}
       && contains (xp_capture ())
            {|"type": "char_location"|}
       && contains (xp_capture ())
            {|"document_title": "Spec Doc"|}
       && contains (xp_capture ())
            "[Source: Spec Doc (https://example.test/spec)]"
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"search"},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_cite","name":"search","input":{}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_cite","content":[{"type":"text","text":"found it","citations":[|}
        ^ native_citation
        ^ {|]}]}]}]}|})
    in
    check "xp anthropic tool-result citations -> chat visible"
      (contains (a2c_capture ()) "found it"
       && contains (a2c_capture ()) "[Source: Spec Doc]"
       && contains reply "hello text");
    (* result path: upstream native citations / annotations
       survive into the inbound result shape *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"hi"}]}|}
    in
    check "xp anthropic result citations -> chat annotations"
      (contains reply {|"annotations":[{"type":"char_location"|}
       && contains reply {|"document_title":"Spec Doc"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","input":"hi"}|}
    in
    check "xp anthropic result citations -> responses annotations"
      (contains reply {|"annotations":[{"type":"char_location"|}
       && contains reply {|"document_title":"Spec Doc"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpchatresp" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"hi"}]}|}
    in
    check "xp responses result annotations -> anthropic native"
      (contains reply {|"citations":[{"type":"char_location"|}
       && contains reply {|"document_title":"Spec Doc"|}
       && contains reply
            "[Source: Spec Doc (https://example.test/spec)]"
       && contains reply "resp hello");
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"hi"}]}|}
    in
    check "xp chat result annotations -> anthropic native"
      (contains reply {|"citations":[{"type":"char_location"|}
       && contains reply {|"document_title":"Spec Doc"|}
       && contains reply
            "[Source: Spec Doc (https://example.test/spec)]"
       && contains reply "cite hello");
    (* stream path: citations_delta / annotation.added /
       delta annotations cross to each inbound shape *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"hi"}]}|}
    in
    check "xp anthropic stream citations -> chat delta annotations"
      (contains reply {|"annotations":[{"type":"char_location"|}
       && contains reply {|"document_title":"Spec Doc"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","stream":true,"input":"hi"}|}
    in
    check "xp anthropic stream citations -> responses annotation"
      (contains reply "response.output_text.annotation.added"
       && contains reply {|"type":"char_location"|}
       && contains reply {|"annotations":[{"type":"char_location"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpchatresp" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":"hi"}]}|}
    in
    check "xp responses stream annotation -> anthropic citations_delta"
      (contains reply {|"type":"citations_delta"|}
       && contains reply {|"type":"char_location"|}
       && contains reply {|"document_title":"Spec Doc"|}
       && contains reply {|"text":"Hel"|}
       && contains reply {|"text":"lo"|});
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":"hi"}]}|}
    in
    check "xp chat stream annotations -> anthropic citations_delta"
      (contains reply {|"type":"citations_delta"|}
       && contains reply {|"document_title":"Spec Doc"|}
       && contains reply
            "[Source: Spec Doc (https://example.test/spec)]"
       && contains reply "cite hello");
    (* Gemini citationMetadata: candidate citationSources
       parse verbatim into canonical annotations, ride
       Chat/Responses annotations, read out as a visible
       source line on Anthropic, restore as
       citationMetadata on the Gemini emit (mixed with a
       url_citation that stays visible), stay visible on
       the tool-result wire, and tolerate empty / missing /
       bare sources; stream chunks repeat the metadata
       cumulatively and must not duplicate a source *)
    let gem_citation =
      {|{"startIndex":0,"endIndex":9,"uri":"https://example.test/gem-spec","title":"Gem Spec","license":"CC-BY","publicationDate":{"year":2024,"month":5,"day":6}}|}
    in
    let reply =
      post_path "xpgem1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"cite-probe"}]}|}
    in
    check "xp gemini result citations -> chat annotations"
      (contains reply
         {|"annotations":[{"startIndex":0,"endIndex":9,"uri":"https://example.test/gem-spec","title":"Gem Spec","license":"CC-BY","publicationDate":{"year":2024,"month":5,"day":6}}|}
       && contains reply
            {|{"startIndex":10,"endIndex":14,"uri":"https://example.test/gem-two","title":"Gem Two"}|}
       && contains reply "gem hello");
    let reply =
      post_path "xpgem1" "/v1/responses"
        {|{"model":"m1","input":"cite-probe"}|}
    in
    check "xp gemini result citations -> responses annotations"
      (contains reply
         {|"annotations":[{"startIndex":0,"endIndex":9,"uri":"https://example.test/gem-spec"|}
       && contains reply {|"license":"CC-BY"|}
       && contains reply "gem hello");
    let reply =
      post_path "xpgem1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"cite-probe"}]}|}
    in
    check "xp gemini result citations -> anthropic visible"
      (contains reply
         "[Source: Gem Spec (https://example.test/gem-spec)]"
       && contains reply
            "[Source: Gem Two (https://example.test/gem-two)]"
       && not (contains reply "citationMetadata")
       && not (contains reply {|"annotations"|})
       && not (contains reply {|"citations":|})
       && contains reply "gem hello");
    let reply =
      post_path "xpgem1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":"cite it"},{"role":"assistant","content":[{"type":"text","text":"see spec","annotations":[|}
        ^ gem_citation ^ "," ^ annotation
        ^ {|]}]},{"role":"user","content":"ok"}]}|})
    in
    check "xp gemini citations -> gemini citationMetadata"
      (contains (xp_capture ())
         {|"citationMetadata": {"citationSources": [{"startIndex": 0, "endIndex": 9, "uri": "https://example.test/gem-spec", "title": "Gem Spec", "license": "CC-BY", "publicationDate": {"year": 2024, "month": 5, "day": 6}}]}|}
       && contains (xp_capture ())
            "[Source: Spec Doc (https://example.test/spec)]"
       && not (contains (xp_capture ()) "[Source: Gem Spec")
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "gem hello");
    let reply =
      post_path "xpgem1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"cite it"},{"role":"assistant","content":[{"type":"text","text":"see spec","citations":[|}
        ^ gem_citation
        ^ {|]}]},{"role":"user","content":"ok"}]}|})
    in
    check "xp anthropic-held gemini citation -> gemini metadata"
      (contains (xp_capture ()) {|"citationMetadata": {|}
       && contains (xp_capture ())
            {|"uri": "https://example.test/gem-spec"|}
       && not (contains (xp_capture ()) "[Source: Gem Spec")
       && contains reply "gem hello");
    let reply =
      post_path "xpgem1" "/v1/responses"
        ({|{"model":"m1","input":[{"role":"user","content":[{"type":"input_text","text":"cite it"}]},{"role":"assistant","content":[{"type":"output_text","text":"see spec","annotations":[|}
        ^ gem_citation
        ^ {|]}]},{"role":"user","content":[{"type":"input_text","text":"ok"}]}]}|})
    in
    check "xp responses-held gemini citation -> gemini metadata"
      (contains (xp_capture ()) {|"citationMetadata": {|}
       && contains (xp_capture ()) {|"license": "CC-BY"|}
       && not (contains (xp_capture ()) "[Source: Gem Spec")
       && contains reply "gem hello");
    let reply =
      post_path "xpgem1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"hi"},{"role":"assistant","content":"plain answer"},{"role":"user","content":"ok"}]}|}
    in
    check "xp unannotated -> gemini no citationMetadata"
      (not (contains (xp_capture ()) "citationMetadata")
       && contains reply "gem hello"
       && not (contains reply {|"annotations"|}));
    let reply =
      post_path "xpgem1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":"search"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_gcite","type":"function","function":{"name":"search","arguments":"{}"}}]},{"role":"tool","tool_call_id":"call_gcite","content":[{"type":"text","text":"found it","annotations":[|}
        ^ gem_citation ^ {|]}]}]}|})
    in
    check "xp tool-result gemini citation -> gemini visible"
      (contains (xp_capture ()) "found it"
       && contains (xp_capture ())
            "[Source: Gem Spec (https://example.test/gem-spec)]"
       && not (contains (xp_capture ()) "citationMetadata")
       && contains reply "gem hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":"search"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_gcite","type":"function","function":{"name":"search","arguments":"{}"}}]},{"role":"tool","tool_call_id":"call_gcite","content":[{"type":"text","text":"found it","annotations":[|}
        ^ gem_citation ^ {|]}]}]}|})
    in
    check "xp tool-result gemini citation -> anthropic visible"
      (contains (xp_capture ()) {|"type": "tool_result"|}
       && contains (xp_capture ())
            "[Source: Gem Spec (https://example.test/gem-spec)]"
       && not (contains (xp_capture ()) "citationMetadata")
       && contains reply "ant hello");
    let reply =
      post_path "xpgem1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"cite-empty"}]}|}
    in
    check "xp gemini empty citationSources -> no annotations"
      (contains reply "gem hello"
       && not (contains reply {|"annotations"|}));
    let reply =
      post_path "xpgem1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"cite-nometa"}]}|}
    in
    check "xp gemini citationMetadata {} -> no annotations"
      (contains reply "gem hello"
       && not (contains reply {|"annotations"|}));
    let reply =
      post_path "xpgem1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"cite-bare"}]}|}
    in
    check "xp gemini bare citation sources -> chat annotations"
      (contains reply
         {|"annotations":[{"uri":"https://example.test/bare"},{"startIndex":2,"endIndex":5},{}]|}
       && not (contains reply "junk")
       && contains reply "gem hello");
    let reply =
      post_path "xpgem1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"cite-bare"}]}|}
    in
    check "xp gemini bare citation sources -> anthropic visible"
      (contains reply "[Source: https://example.test/bare]"
       && contains reply
            {|[Source: {\"startIndex\":2,\"endIndex\":5}]|}
       && contains reply "[Source: {}]"
       && contains reply "gem hello");
    let reply =
      post_path "xpgem1" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"cite-probe"}]}|}
    in
    check "xp gemini stream citations -> chat delta annotations"
      (count_occurrences reply "https://example.test/gem-spec"
       = 1
       && count_occurrences reply "https://example.test/gem-two"
          = 1
       && contains reply {|"annotations":[{"startIndex":0|}
       && contains reply "gem hello"
       && contains reply "[DONE]");
    let reply =
      post_path "xpgem1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":"cite-probe"}]}|}
    in
    check "xp gemini stream citations -> anthropic visible once"
      (count_occurrences reply
         "[Source: Gem Spec (https://example.test/gem-spec)]"
       = 1
       && count_occurrences reply
            "[Source: Gem Two (https://example.test/gem-two)]"
          = 1
       && not (contains reply "citationMetadata")
       && contains reply "gem hello"
       && contains reply "event: message_stop");
    let reply =
      post_path "xpgem1" "/v1/responses"
        {|{"model":"m1","stream":true,"input":"cite-probe"}|}
    in
    check "xp gemini stream citations -> responses annotation"
      (contains reply "response.output_text.annotation.added"
       && count_occurrences reply
            "https://example.test/gem-spec"
          = 2
       && count_occurrences reply "https://example.test/gem-two"
          = 2
       && contains reply "gem hello"
       && contains reply "response.completed");
    let reply =
      post_path "xpgem1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":"cite-empty"}]}|}
    in
    check "xp gemini stream empty citations -> anthropic plain"
      (contains reply "gem hello"
       && not (contains reply "[Source:")
       && contains reply "event: message_stop");
    (* Anthropic search_result blocks: nested text-block
       citations canonicalize like text annotations, the
       Anthropic emit restores source/title/content
       natively (also inside tool_result), Chat/Responses
       flatten to header + nested text parts carrying the
       citations as annotations, Gemini reads them out as
       visible source lines, and result/stream search
       blocks surface text + annotations *)
    let search_citation =
      {|{"type":"search_result_location","cited_text":"found spec","source":"https://example.test/search-spec","title":"Search Spec","search_result_index":0,"start_block_index":0,"end_block_index":1}|}
    in
    let search_block =
      {|{"type":"search_result","source":"https://example.test/search-spec","title":"Search Spec","cache_control":{"type":"ephemeral"},"content":[{"type":"text","text":"found spec","citations":[|}
      ^ search_citation
      ^ {|]},{"type":"text","text":"second chunk","citations":[|}
      ^ web_citation ^ {|]}]}|}
    in
    let anthropic_search =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":[|}
      ^ search_block
      ^ {|,{"type":"text","text":"use it"}]}]}|}
    in
    let reply = post_path "a2c1" "/v1/messages" anthropic_search in
    check "xp search_result -> chat annotations"
      (contains (a2c_capture ())
         "[Source: Search Spec (https://example.test/search-spec)]"
       && contains (a2c_capture ()) "found spec"
       && contains (a2c_capture ()) "second chunk"
       && contains (a2c_capture ()) {|"annotations": [|}
       && contains (a2c_capture ())
            {|"type": "search_result_location"|}
       && contains (a2c_capture ()) {|"search_result_index": 0|}
       && contains (a2c_capture ())
            {|"type": "web_search_result_location"|}
       && not (contains (a2c_capture ())
                 {|"type": "search_result"|})
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_search
    in
    check "xp search_result -> responses annotations"
      (contains (xp_capture ()) {|"type": "input_text"|}
       && contains (xp_capture ())
            "[Source: Search Spec (https://example.test/search-spec)]"
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ())
            {|"type": "search_result_location"|}
       && contains (xp_capture ()) {|"end_block_index": 1|}
       && not (contains (xp_capture ())
                 {|"type": "search_result"|})
       && contains reply "resp hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ search_block
        ^ {|,{"type":"text","text":"use it"}]}]}|})
    in
    check "xp search_result -> anthropic native restore"
      (contains (xp_capture ()) {|"type": "search_result"|}
       && contains (xp_capture ())
            {|"source": "https://example.test/search-spec"|}
       && contains (xp_capture ()) {|"title": "Search Spec"|}
       && contains (xp_capture ()) "found spec"
       && contains (xp_capture ()) "second chunk"
       && contains (xp_capture ()) {|"citations": [|}
       && contains (xp_capture ())
            {|"type": "search_result_location"|}
       && contains (xp_capture ())
            {|"type": "web_search_result_location"|}
       && contains (xp_capture ()) {|"cache_control"|}
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "ant hello");
    let reply = post_path "xpgem1" "/v1/messages" anthropic_search in
    check "xp search_result -> gemini visible citation"
      (contains (xp_capture ())
         "[Source: Search Spec (https://example.test/search-spec)]"
       && contains (xp_capture ()) "found spec"
       && contains (xp_capture ())
            "[Source: Web Spec (https://example.test/web)]"
       && not (contains (xp_capture ()) {|"citations"|})
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "gem hello");
    (* tool_result-nested search_result *)
    let anthropic_tool_search =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"search"},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_sr","name":"search","input":{}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_sr","content":[|}
      ^ search_block ^ {|]}]}]}|}
    in
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_tool_search
    in
    check "xp tool-result search_result -> responses annotations"
      (contains (xp_capture ()) {|"type": "function_call_output"|}
       && contains (xp_capture ())
            "[Source: Search Spec (https://example.test/search-spec)]"
       && contains (xp_capture ()) "found spec"
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ())
            {|"type": "search_result_location"|}
       && contains reply "resp hello");
    let reply =
      post_path "a2c1" "/v1/messages" anthropic_tool_search
    in
    check "xp tool-result search_result -> chat visible"
      (contains (a2c_capture ()) {|"role": "tool"|}
       && contains (a2c_capture ())
            "[Source: Search Spec (https://example.test/search-spec)]"
       && contains (a2c_capture ()) "found spec"
       && contains (a2c_capture ()) "[Source: Search Spec]"
       && contains reply "hello text");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":"search"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_sr","type":"function","function":{"name":"search","arguments":"{}"}}]},{"role":"tool","tool_call_id":"call_sr","content":[|}
        ^ search_block ^ {|]}]}|})
    in
    check "xp tool-result search_result -> anthropic native"
      (contains (xp_capture ()) {|"type": "tool_result"|}
       && contains (xp_capture ()) {|"type": "search_result"|}
       && contains (xp_capture ())
            {|"source": "https://example.test/search-spec"|}
       && contains (xp_capture ()) {|"citations": [|}
       && contains (xp_capture ())
            {|"type": "search_result_location"|}
       && contains reply "ant hello");
    (* a search_result without nested citations still
       restores its structure, and flattens without an
       annotations key *)
    let bare_search_block =
      {|{"type":"search_result","source":"https://example.test/bare","title":"Bare Result","content":[{"type":"text","text":"bare chunk"}]}|}
    in
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ bare_search_block ^ {|]}]}|})
    in
    check "xp bare search_result -> anthropic native restore"
      (contains (xp_capture ()) {|"type": "search_result"|}
       && contains (xp_capture ()) {|"title": "Bare Result"|}
       && contains (xp_capture ()) "bare chunk"
       && not (contains (xp_capture ()) {|"citations"|})
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":[|}
        ^ bare_search_block ^ {|]}]}|})
    in
    check "xp bare search_result -> chat no annotations key"
      (contains (a2c_capture ())
         "[Source: Bare Result (https://example.test/bare)]"
       && contains (a2c_capture ()) "bare chunk"
       && not (contains (a2c_capture ()) {|"annotations"|})
       && contains reply "hello text");
    (* result path: upstream search_result block surfaces
       nested text + citations as annotations / native *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"search-result-probe"}]}|}
    in
    check "xp anthropic result search_result -> chat annotations"
      (contains reply "found spec"
       && contains reply
            {|"type":"search_result_location"|}
       && contains reply {|"search_result_index":0|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","input":"search-result-probe"}|}
    in
    check "xp anthropic result search_result -> responses annotations"
      (contains reply "found spec"
       && contains reply {|"annotations":[{|}
       && contains reply
            {|"type":"search_result_location"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"search-result-probe"}]}|}
    in
    check "xp chat result search_result -> anthropic native"
      (contains reply "found spec"
       && contains reply
            {|"citations":[{"type":"search_result_location"|}
       && contains reply {|"title":"Search Spec"|}
       && contains reply "cite hello");
    (* stream path: content_block_start search_result /
       chat delta search_result part *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"search-result-probe"}]}|}
    in
    check "xp anthropic stream search_result -> chat annotations"
      (contains reply "found spec"
       && contains reply
            {|"annotations":[{"type":"search_result_location"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","stream":true,"input":"search-result-probe"}|}
    in
    check "xp anthropic stream search_result -> responses annotation"
      (contains reply "response.output_text.annotation.added"
       && contains reply
            {|"type":"search_result_location"|}
       && contains reply "found spec"
       && contains reply "ant hello");
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":"search-result-probe"}]}|}
    in
    check "xp chat stream search_result -> anthropic citations_delta"
      (contains reply {|"type":"citations_delta"|}
       && contains reply
            {|"type":"search_result_location"|}
       && contains reply "found spec"
       && contains reply "cite hello");
    (* Anthropic web_search_tool_result blocks: content
       (web_search_result list or error object) rides
       verbatim, the Anthropic emit restores
       tool_use_id/content natively (also inside
       tool_result), Chat/Responses flatten to source-line
       text parts carrying each result object verbatim as
       an annotation, Gemini reads them out as visible
       source lines with page_age/encrypted_content shown,
       and result/stream web blocks surface text +
       annotations *)
    let web_block =
      {|{"type":"web_search_tool_result","tool_use_id":"srvtoolu_1","cache_control":{"type":"ephemeral"},"content":[{"type":"web_search_result","url":"https://example.test/web-one","title":"Web One","encrypted_content":"enc-web-1","page_age":"2026-12-01"},{"type":"web_search_result","url":"https://example.test/web-two","title":"Web Two","encrypted_content":"enc-web-2","page_age":null}]}|}
    in
    let web_error_block =
      {|{"type":"web_search_tool_result","tool_use_id":"srvtoolu_2","content":{"type":"web_search_tool_result_error","error_code":"max_uses_exceeded"}}|}
    in
    let anthropic_web =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"search it"},{"role":"assistant","content":[{"type":"text","text":"searching"},|}
      ^ web_block
      ^ {|,{"type":"text","text":"use it"}]}]}|}
    in
    let reply = post_path "a2c1" "/v1/messages" anthropic_web in
    check "xp web_search_tool_result -> chat annotations"
      (contains (a2c_capture ())
         "[Source: Web One (https://example.test/web-one)]"
       && contains (a2c_capture ())
            "[Source: Web Two (https://example.test/web-two)]"
       && contains (a2c_capture ()) {|"annotations": [|}
       && contains (a2c_capture ())
            {|"type": "web_search_result"|}
       && contains (a2c_capture ())
            {|"encrypted_content": "enc-web-1"|}
       && contains (a2c_capture ())
            {|"encrypted_content": "enc-web-2"|}
       && contains (a2c_capture ())
            {|"page_age": "2026-12-01"|}
       && not (contains (a2c_capture ())
                 {|"type": "web_search_tool_result"|})
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_web
    in
    check "xp web_search_tool_result -> responses annotations"
      (contains (xp_capture ()) {|"type": "input_text"|}
       && contains (xp_capture ())
            "[Source: Web One (https://example.test/web-one)]"
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ())
            {|"type": "web_search_result"|}
       && contains (xp_capture ())
            {|"encrypted_content": "enc-web-1"|}
       && contains (xp_capture ())
            {|"page_age": "2026-12-01"|}
       && not (contains (xp_capture ())
                 {|"type": "web_search_tool_result"|})
       && contains reply "resp hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ web_block
        ^ {|,{"type":"text","text":"use it"}]}]}|})
    in
    check "xp web_search_tool_result -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "web_search_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_1"|}
       && contains (xp_capture ())
            {|"type": "web_search_result"|}
       && contains (xp_capture ())
            {|"url": "https://example.test/web-one"|}
       && contains (xp_capture ()) {|"title": "Web One"|}
       && contains (xp_capture ())
            {|"encrypted_content": "enc-web-1"|}
       && contains (xp_capture ())
            {|"encrypted_content": "enc-web-2"|}
       && contains (xp_capture ())
            {|"page_age": "2026-12-01"|}
       && contains (xp_capture ()) {|"cache_control"|}
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "ant hello");
    let reply = post_path "xpgem1" "/v1/messages" anthropic_web in
    check "xp web_search_tool_result -> gemini visible citation"
      (contains (xp_capture ())
         "[Source: Web One (https://example.test/web-one), page_age: 2026-12-01, encrypted_content: enc-web-1]"
       && contains (xp_capture ())
            "[Source: Web Two (https://example.test/web-two), encrypted_content: enc-web-2]"
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "gem hello");
    (* error shape on each wire *)
    let anthropic_web_error =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[|}
      ^ web_error_block ^ {|]}]}|}
    in
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ web_error_block ^ {|]}]}|})
    in
    check "xp web_search error -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "web_search_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_2"|}
       && contains (xp_capture ())
            {|"type": "web_search_tool_result_error"|}
       && contains (xp_capture ())
            {|"error_code": "max_uses_exceeded"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages" anthropic_web_error
    in
    check "xp web_search error -> chat visible + annotation"
      (contains (a2c_capture ())
         "[Web search error: max_uses_exceeded]"
       && contains (a2c_capture ())
            {|"type": "web_search_tool_result_error"|}
       && contains (a2c_capture ())
            {|"error_code": "max_uses_exceeded"|}
       && contains reply "hello text");
    let reply =
      post_path "xpgem1" "/v1/messages" anthropic_web_error
    in
    check "xp web_search error -> gemini visible"
      (contains (xp_capture ())
         "[Web search error: max_uses_exceeded]"
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "gem hello");
    (* tool_result-nested web_search_tool_result *)
    let anthropic_tool_web =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"search"},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_ws","name":"search","input":{}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_ws","content":[|}
      ^ web_block ^ {|]}]}]}|}
    in
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_tool_web
    in
    check "xp tool-result web_search -> responses annotations"
      (contains (xp_capture ()) {|"type": "function_call_output"|}
       && contains (xp_capture ())
            "[Source: Web One (https://example.test/web-one)]"
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ())
            {|"encrypted_content": "enc-web-1"|}
       && contains reply "resp hello");
    let reply =
      post_path "a2c1" "/v1/messages" anthropic_tool_web
    in
    check "xp tool-result web_search -> chat visible"
      (contains (a2c_capture ()) {|"role": "tool"|}
       && contains (a2c_capture ())
            "[Source: Web One (https://example.test/web-one)"
       && contains (a2c_capture ()) "enc-web-1"
       && contains reply "hello text");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":"search"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_ws","type":"function","function":{"name":"search","arguments":"{}"}}]},{"role":"tool","tool_call_id":"call_ws","content":[|}
        ^ web_block ^ {|]}]}|})
    in
    check "xp tool-result web_search -> anthropic native"
      (contains (xp_capture ()) {|"type": "tool_result"|}
       && contains (xp_capture ())
            {|"type": "web_search_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_1"|}
       && contains (xp_capture ())
            {|"encrypted_content": "enc-web-1"|}
       && contains reply "ant hello");
    (* empty content list still restores, and flattens
       without an annotations key *)
    let empty_web_block =
      {|{"type":"web_search_tool_result","tool_use_id":"srvtoolu_0","content":[]}|}
    in
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ empty_web_block ^ {|]}]}|})
    in
    check "xp empty web_search -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "web_search_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_0"|}
       && contains (xp_capture ()) {|"content": []|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[|}
        ^ empty_web_block ^ {|]}]}|})
    in
    check "xp empty web_search -> chat no annotations key"
      (not (contains (a2c_capture ()) {|"annotations"|})
       && not (contains (a2c_capture ()) "[Source:")
       && contains reply "hello text");
    (* result path: upstream web_search_tool_result block
       surfaces source lines + result objects as
       annotations / visible *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"web-search-probe"}]}|}
    in
    check "xp anthropic result web_search -> chat annotations"
      (contains reply
         "[Source: Web One (https://example.test/web-one)]"
       && contains reply {|"type":"web_search_result"|}
       && contains reply {|"encrypted_content":"enc-web-1"|}
       && contains reply {|"page_age":"2026-12-01"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","input":"web-search-probe"}|}
    in
    check "xp anthropic result web_search -> responses annotations"
      (contains reply
         "[Source: Web One (https://example.test/web-one)]"
       && contains reply {|"annotations":[{|}
       && contains reply {|"type":"web_search_result"|}
       && contains reply {|"encrypted_content":"enc-web-1"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"web-search-error-probe"}]}|}
    in
    check "xp anthropic result web_search error -> chat visible"
      (contains reply "[Web search error: max_uses_exceeded]"
       && contains reply
            {|"type":"web_search_tool_result_error"|}
       && contains reply {|"error_code":"max_uses_exceeded"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"web-search-probe"}]}|}
    in
    check "xp chat result web_search -> anthropic visible"
      (contains reply
         "[Source: Web One (https://example.test/web-one)"
       && contains reply "enc-web-1"
       && contains reply "cite hello");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"web-search-probe"}]}|}
    in
    check "xp responses result web_search -> chat annotations"
      (contains reply
         "[Source: Web One (https://example.test/web-one)]"
       && contains reply {|"type":"web_search_result"|}
       && contains reply {|"encrypted_content":"enc-web-1"|}
       && contains reply "resp hello");
    (* stream path: content_block_start
       web_search_tool_result / chat delta part /
       responses output_item.done *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"web-search-probe"}]}|}
    in
    check "xp anthropic stream web_search -> chat annotations"
      (contains reply
         "[Source: Web One (https://example.test/web-one)]"
       && contains reply
            {|"annotations":[{"type":"web_search_result"|}
       && contains reply {|"encrypted_content":"enc-web-1"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","stream":true,"input":"web-search-probe"}|}
    in
    check "xp anthropic stream web_search -> responses annotation"
      (contains reply "response.output_text.annotation.added"
       && contains reply {|"type":"web_search_result"|}
       && contains reply {|"encrypted_content":"enc-web-1"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":"web-search-probe"}]}|}
    in
    check "xp chat stream web_search -> anthropic visible"
      (contains reply
         "[Source: Web One (https://example.test/web-one)"
       && contains reply "enc-web-1"
       && contains reply "enc-web-2"
       && contains reply "cite hello");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"web-search-probe"}]}|}
    in
    check "xp responses stream web_search -> chat annotations"
      (contains reply
         "[Source: Web One (https://example.test/web-one)]"
       && contains reply {|"type":"web_search_result"|}
       && contains reply {|"encrypted_content":"enc-web-1"|}
       && contains reply {|"content":"Hel"|});
    (* Anthropic server_tool_use blocks: id/name/input
       (nested object) ride verbatim, the Anthropic emit
       restores them natively (also inside tool_result),
       Chat/Responses flatten to a visible text part
       carrying the whole block verbatim as an annotation,
       Gemini reads them out as a visible line with id and
       input shown, and result/stream server blocks
       surface text + annotation (streamed input_json_delta
       fragments assemble, never a client tool call) *)
    let server_block =
      {|{"type":"server_tool_use","id":"srvtoolu_1","name":"web_search","cache_control":{"type":"ephemeral"},"input":{"query":"ocaml docs","options":{"limit":3,"safe":true}}}|}
    in
    let code_block =
      {|{"type":"server_tool_use","id":"srvtoolu_9","name":"code_execution","cache_control":{"type":"ephemeral"},"input":{"code":"print(1)","env":{"lang":"python"},"timeout":30}}|}
    in
    let anthropic_server =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"search it"},{"role":"assistant","content":[{"type":"text","text":"searching"},|}
      ^ server_block
      ^ {|,{"type":"text","text":"use it"}]}]}|}
    in
    let reply = post_path "a2c1" "/v1/messages" anthropic_server in
    check "xp server_tool_use -> chat annotations"
      (contains (a2c_capture ()) "[Server tool use: web_search {"
       && contains (a2c_capture ()) {|"annotations": [|}
       && contains (a2c_capture ())
            {|"type": "server_tool_use"|}
       && contains (a2c_capture ()) {|"id": "srvtoolu_1"|}
       && contains (a2c_capture ()) {|"name": "web_search"|}
       && contains (a2c_capture ()) {|"query": "ocaml docs"|}
       && contains (a2c_capture ()) {|"limit": 3|}
       && contains (a2c_capture ()) {|"safe": true|}
       && contains (a2c_capture ()) {|"cache_control"|}
       && not (contains (a2c_capture ()) {|"tool_calls"|})
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_server
    in
    check "xp server_tool_use -> responses annotations"
      (contains (xp_capture ()) {|"type": "output_text"|}
       && contains (xp_capture ()) "[Server tool use: web_search {"
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ())
            {|"type": "server_tool_use"|}
       && contains (xp_capture ()) {|"id": "srvtoolu_1"|}
       && contains (xp_capture ()) {|"query": "ocaml docs"|}
       && contains (xp_capture ()) {|"limit": 3|}
       && not (contains (xp_capture ())
                 {|"type": "function_call"|})
       && contains reply "resp hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ code_block
        ^ {|,{"type":"text","text":"use it"}]}]}|})
    in
    check "xp server_tool_use -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "server_tool_use"|}
       && contains (xp_capture ()) {|"id": "srvtoolu_9"|}
       && contains (xp_capture ())
            {|"name": "code_execution"|}
       && contains (xp_capture ()) {|"code": "print(1)"|}
       && contains (xp_capture ()) {|"lang": "python"|}
       && contains (xp_capture ()) {|"timeout": 30|}
       && contains (xp_capture ()) {|"cache_control"|}
       && not (contains (xp_capture ()) {|"annotations"|})
       && not (contains (xp_capture ()) {|"type": "tool_use"|})
       && contains reply "ant hello");
    let reply = post_path "xpgem1" "/v1/messages" anthropic_server in
    check "xp server_tool_use -> gemini visible"
      (contains (xp_capture ())
         "[Server tool use: web_search (srvtoolu_1) {"
       && contains (xp_capture ()) "ocaml docs"
       && contains (xp_capture ()) "limit"
       && not (contains (xp_capture ()) {|"annotations"|})
       && not (contains (xp_capture ()) "functionCall")
       && contains reply "gem hello");
    (* tolerated Responses inbound shapes: top-level item
       and message content part *)
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","input":[|} ^ server_block ^ {|]}|})
    in
    check "xp responses item server_tool_use -> anthropic native"
      (contains (xp_capture ())
         {|"type": "server_tool_use"|}
       && contains (xp_capture ()) {|"id": "srvtoolu_1"|}
       && contains (xp_capture ()) {|"query": "ocaml docs"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/responses"
        ({|{"model":"m1","input":[{"role":"assistant","content":[|}
        ^ server_block ^ {|]}]}|})
    in
    check "xp responses part server_tool_use -> chat annotations"
      (contains (a2c_capture ()) "[Server tool use: web_search {"
       && contains (a2c_capture ())
            {|"type": "server_tool_use"|}
       && contains (a2c_capture ()) {|"query": "ocaml docs"|}
       && contains reply "hello text");
    (* tool_result-nested server_tool_use *)
    let anthropic_tool_server =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"search"},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_st","name":"search","input":{}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_st","content":[|}
      ^ server_block ^ {|]}]}]}|}
    in
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_tool_server
    in
    check "xp tool-result server_tool_use -> responses annotations"
      (contains (xp_capture ()) {|"type": "function_call_output"|}
       && contains (xp_capture ()) "[Server tool use: web_search {"
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ())
            {|"type": "server_tool_use"|}
       && contains (xp_capture ()) {|"query": "ocaml docs"|}
       && contains reply "resp hello");
    let reply =
      post_path "a2c1" "/v1/messages" anthropic_tool_server
    in
    check "xp tool-result server_tool_use -> chat visible"
      (contains (a2c_capture ()) {|"role": "tool"|}
       && contains (a2c_capture ())
            "[Server tool use: web_search (srvtoolu_1) {"
       && contains (a2c_capture ()) "ocaml docs"
       && contains reply "hello text");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":"search"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_st","type":"function","function":{"name":"search","arguments":"{}"}}]},{"role":"tool","tool_call_id":"call_st","content":[|}
        ^ server_block ^ {|]}]}|})
    in
    check "xp tool-result server_tool_use -> anthropic native"
      (contains (xp_capture ()) {|"type": "tool_result"|}
       && contains (xp_capture ())
            {|"type": "server_tool_use"|}
       && contains (xp_capture ()) {|"id": "srvtoolu_1"|}
       && contains (xp_capture ()) {|"query": "ocaml docs"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpgem1" "/v1/messages" anthropic_tool_server
    in
    check "xp tool-result server_tool_use -> gemini visible"
      (contains (xp_capture ()) "functionResponse"
       && contains (xp_capture ())
            "[Server tool use: web_search (srvtoolu_1) {"
       && contains (xp_capture ()) "ocaml docs"
       && contains reply "gem hello");
    (* minimal block: name only, no invented id/input *)
    let minimal_block =
      {|{"type":"server_tool_use","name":"web_fetch"}|}
    in
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ minimal_block ^ {|]}]}|})
    in
    check "xp minimal server_tool_use -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "server_tool_use"|}
       && contains (xp_capture ()) {|"name": "web_fetch"|}
       && not (contains (xp_capture ()) {|"input":|})
       && not (contains (xp_capture ()) {|"id":|})
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[|}
        ^ minimal_block ^ {|]}]}|})
    in
    check "xp minimal server_tool_use -> chat annotation"
      (contains (a2c_capture ()) "[Server tool use: web_fetch]"
       && contains (a2c_capture ())
            {|"type": "server_tool_use"|}
       && not (contains (a2c_capture ()) {|"input":|})
       && contains reply "hello text");
    (* server_tool_use paired with its web_search_tool_result *)
    let reply =
      post_path "a2c1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[|}
        ^ server_block ^ "," ^ web_block ^ {|]}]}|})
    in
    check "xp server_tool_use + web result -> chat annotations"
      (contains (a2c_capture ()) "[Server tool use: web_search {"
       && contains (a2c_capture ())
            {|"type": "server_tool_use"|}
       && contains (a2c_capture ())
            "[Source: Web One (https://example.test/web-one)]"
       && contains (a2c_capture ())
            {|"type": "web_search_result"|}
       && contains (a2c_capture ())
            {|"encrypted_content": "enc-web-1"|}
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[|}
        ^ code_block ^ {|]}]}|})
    in
    check "xp code_execution server_tool_use -> responses"
      (contains (xp_capture ()) "[Server tool use: code_execution {"
       && contains (xp_capture ())
            {|"name": "code_execution"|}
       && contains (xp_capture ()) {|"code": "print(1)"|}
       && contains (xp_capture ()) {|"lang": "python"|}
       && contains (xp_capture ()) {|"timeout": 30|}
       && contains reply "resp hello");
    (* result path: upstream server_tool_use block surfaces
       plain line + whole block as annotation / visible *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"server-tool-probe"}]}|}
    in
    check "xp anthropic result server_tool_use -> chat annotations"
      (contains reply "[Server tool use: web_search {"
       && contains reply {|"type":"server_tool_use"|}
       && contains reply {|"id":"srvtoolu_1"|}
       && contains reply {|"query":"ocaml docs"|}
       && contains reply {|"limit":3|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","input":"server-tool-probe"}|}
    in
    check "xp anthropic result server_tool_use -> responses"
      (contains reply "[Server tool use: web_search {"
       && contains reply {|"annotations":[{|}
       && contains reply {|"type":"server_tool_use"|}
       && contains reply {|"query":"ocaml docs"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"server-tool-probe"}]}|}
    in
    check "xp chat result server_tool_use -> anthropic visible"
      (contains reply
         "[Server tool use: web_search (srvtoolu_1) {"
       && contains reply "ocaml docs"
       && contains reply "limit"
       && contains reply "cite hello");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"server-tool-probe"}]}|}
    in
    check "xp responses result server_tool_use -> chat annotations"
      (contains reply "[Server tool use: web_search {"
       && contains reply {|"type":"server_tool_use"|}
       && contains reply {|"query":"ocaml docs"|}
       && contains reply "resp hello");
    (* stream path: anthropic content_block_start +
       input_json_delta fragments + stop / chat delta part /
       responses output_item.done *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"server-tool-probe"}]}|}
    in
    check "xp anthropic stream server_tool_use -> chat annotations"
      (contains reply "[Server tool use: web_search {"
       && contains reply
            {|"annotations":[{"type":"server_tool_use"|}
       && contains reply {|"id":"srvtoolu_1"|}
       && contains reply {|"query":"ocaml docs"|}
       && contains reply {|"limit":3|}
       && contains reply {|"safe":true|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","stream":true,"input":"server-tool-probe"}|}
    in
    check "xp anthropic stream server_tool_use -> responses"
      (contains reply "response.output_text.annotation.added"
       && contains reply {|"type":"server_tool_use"|}
       && contains reply {|"query":"ocaml docs"|}
       && contains reply {|"limit":3|}
       && contains reply "ant hello");
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":"server-tool-probe"}]}|}
    in
    check "xp chat stream server_tool_use -> anthropic visible"
      (contains reply
         "[Server tool use: web_search (srvtoolu_1) {"
       && contains reply "ocaml docs"
       && contains reply "limit"
       && contains reply "cite hello");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"server-tool-probe"}]}|}
    in
    check "xp responses stream server_tool_use -> chat annotations"
      (contains reply "[Server tool use: web_search {"
       && contains reply {|"type":"server_tool_use"|}
       && contains reply {|"query":"ocaml docs"|}
       && contains reply {|"content":"Hel"|});
    (* Anthropic web_fetch_tool_result blocks: content
       (web_fetch_result {url, retrieved_at, content:
       document block} or error object) rides verbatim, the
       Anthropic emit restores tool_use_id/content natively
       (also inside tool_result), Chat/Responses flatten to
       a source-line + fetched-text part carrying the
       content object verbatim as an annotation, Gemini
       reads it out visibly with retrieved_at and the
       document context/citations/source shown, and
       result/stream fetch blocks surface text +
       annotations. Other server tool results
       (tool_search / ...) are not carried yet *)
    let fetch_block =
      {|{"type":"web_fetch_tool_result","tool_use_id":"srvtoolu_3","cache_control":{"type":"ephemeral"},"content":{"type":"web_fetch_result","url":"https://example.test/fetch-one","retrieved_at":"2026-12-02T03:04:05Z","content":{"type":"document","title":"Fetch One","context":"fetched page context","citations":{"enabled":true},"source":{"type":"text","media_type":"text/plain","data":"fetched page body"}}}}|}
    in
    let fetch_error_block =
      {|{"type":"web_fetch_tool_result","tool_use_id":"srvtoolu_4","content":{"type":"web_fetch_tool_result_error","error_code":"url_not_accessible"}}|}
    in
    let anthropic_fetch =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"fetch it"},{"role":"assistant","content":[{"type":"text","text":"fetching"},|}
      ^ fetch_block
      ^ {|,{"type":"text","text":"use it"}]}]}|}
    in
    let reply = post_path "a2c1" "/v1/messages" anthropic_fetch in
    check "xp web_fetch_tool_result -> chat annotations"
      (contains (a2c_capture ())
         "[Source: Fetch One (https://example.test/fetch-one)]"
       && contains (a2c_capture ()) "fetched page context"
       && contains (a2c_capture ()) "fetched page body"
       && contains (a2c_capture ()) {|"annotations": [|}
       && contains (a2c_capture ())
            {|"type": "web_fetch_result"|}
       && contains (a2c_capture ())
            {|"retrieved_at": "2026-12-02T03:04:05Z"|}
       && contains (a2c_capture ()) {|"title": "Fetch One"|}
       && contains (a2c_capture ()) {|"enabled": true|}
       && contains (a2c_capture ())
            {|"data": "fetched page body"|}
       && not (contains (a2c_capture ())
                 {|"type": "web_fetch_tool_result"|})
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_fetch
    in
    check "xp web_fetch_tool_result -> responses annotations"
      (contains (xp_capture ()) {|"type": "input_text"|}
       && contains (xp_capture ())
            "[Source: Fetch One (https://example.test/fetch-one)]"
       && contains (xp_capture ()) "fetched page body"
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ())
            {|"type": "web_fetch_result"|}
       && contains (xp_capture ())
            {|"retrieved_at": "2026-12-02T03:04:05Z"|}
       && not (contains (xp_capture ())
                 {|"type": "web_fetch_tool_result"|})
       && contains reply "resp hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ fetch_block
        ^ {|,{"type":"text","text":"use it"}]}]}|})
    in
    check "xp web_fetch_tool_result -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "web_fetch_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_3"|}
       && contains (xp_capture ())
            {|"type": "web_fetch_result"|}
       && contains (xp_capture ())
            {|"url": "https://example.test/fetch-one"|}
       && contains (xp_capture ())
            {|"retrieved_at": "2026-12-02T03:04:05Z"|}
       && contains (xp_capture ()) {|"type": "document"|}
       && contains (xp_capture ()) {|"title": "Fetch One"|}
       && contains (xp_capture ())
            {|"context": "fetched page context"|}
       && contains (xp_capture ()) {|"enabled": true|}
       && contains (xp_capture ())
            {|"data": "fetched page body"|}
       && contains (xp_capture ()) {|"cache_control"|}
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "ant hello");
    let reply = post_path "xpgem1" "/v1/messages" anthropic_fetch in
    check "xp web_fetch_tool_result -> gemini visible"
      (contains (xp_capture ())
         "[Source: Fetch One (https://example.test/fetch-one), retrieved_at: 2026-12-02T03:04:05Z]"
       && contains (xp_capture ()) "fetched page context"
       && contains (xp_capture ()) "fetched page body"
       && contains (xp_capture ()) "citations:"
       && contains (xp_capture ()) "\\\"enabled\\\":true"
       && contains (xp_capture ())
            "source: text, media_type: text/plain"
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "gem hello");
    (* error shape on each wire *)
    let anthropic_fetch_error =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[|}
      ^ fetch_error_block ^ {|]}]}|}
    in
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ fetch_error_block ^ {|]}]}|})
    in
    check "xp web_fetch error -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "web_fetch_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_4"|}
       && contains (xp_capture ())
            {|"type": "web_fetch_tool_result_error"|}
       && contains (xp_capture ())
            {|"error_code": "url_not_accessible"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages" anthropic_fetch_error
    in
    check "xp web_fetch error -> chat visible + annotation"
      (contains (a2c_capture ())
         "[Web fetch error: url_not_accessible]"
       && contains (a2c_capture ())
            {|"type": "web_fetch_tool_result_error"|}
       && contains (a2c_capture ())
            {|"error_code": "url_not_accessible"|}
       && contains reply "hello text");
    let reply =
      post_path "xpgem1" "/v1/messages" anthropic_fetch_error
    in
    check "xp web_fetch error -> gemini visible"
      (contains (xp_capture ())
         "[Web fetch error: url_not_accessible]"
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "gem hello");
    (* tool_result-nested web_fetch_tool_result *)
    let anthropic_tool_fetch =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"fetch"},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_wf","name":"fetch","input":{}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_wf","content":[|}
      ^ fetch_block ^ {|]}]}]}|}
    in
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_tool_fetch
    in
    check "xp tool-result web_fetch -> responses annotations"
      (contains (xp_capture ()) {|"type": "function_call_output"|}
       && contains (xp_capture ())
            "[Source: Fetch One (https://example.test/fetch-one)]"
       && contains (xp_capture ()) "fetched page body"
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ())
            {|"retrieved_at": "2026-12-02T03:04:05Z"|}
       && contains reply "resp hello");
    let reply =
      post_path "a2c1" "/v1/messages" anthropic_tool_fetch
    in
    check "xp tool-result web_fetch -> chat visible"
      (contains (a2c_capture ()) {|"role": "tool"|}
       && contains (a2c_capture ())
            "[Source: Fetch One (https://example.test/fetch-one)"
       && contains (a2c_capture ()) "retrieved_at: 2026-12-02"
       && contains (a2c_capture ()) "fetched page body"
       && contains reply "hello text");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":"fetch"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_wf","type":"function","function":{"name":"fetch","arguments":"{}"}}]},{"role":"tool","tool_call_id":"call_wf","content":[|}
        ^ fetch_block ^ {|]}]}|})
    in
    check "xp tool-result web_fetch -> anthropic native"
      (contains (xp_capture ()) {|"type": "tool_result"|}
       && contains (xp_capture ())
            {|"type": "web_fetch_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_3"|}
       && contains (xp_capture ())
            {|"retrieved_at": "2026-12-02T03:04:05Z"|}
       && contains reply "ant hello");
    (* content absent still restores, no invented fields *)
    let empty_fetch_block =
      {|{"type":"web_fetch_tool_result","tool_use_id":"srvtoolu_0"}|}
    in
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ empty_fetch_block ^ {|]}]}|})
    in
    check "xp empty web_fetch -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "web_fetch_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_0"|}
       && not (contains (xp_capture ()) {|"retrieved_at"|})
       && not (contains (xp_capture ()) {|"content": { |})
       && contains reply "ant hello");
    (* base64 document source: data rides verbatim visible *)
    let pdf_fetch_block =
      {|{"type":"web_fetch_tool_result","tool_use_id":"srvtoolu_5","content":{"type":"web_fetch_result","url":"https://example.test/fetch.pdf","retrieved_at":"2026-12-02T03:04:05Z","content":{"type":"document","title":"Fetch PDF","source":{"type":"base64","media_type":"application/pdf","data":"JVBERi0="}}}}|}
    in
    let reply =
      post_path "xpgem1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[|}
        ^ pdf_fetch_block ^ {|]}]}|})
    in
    check "xp web_fetch base64 document -> gemini visible"
      (contains (xp_capture ())
         "[Source: Fetch PDF (https://example.test/fetch.pdf), retrieved_at: 2026-12-02T03:04:05Z]"
       && contains (xp_capture ())
            "source: base64, media_type: application/pdf, data: JVBERi0="
       && contains reply "gem hello");
    (* tolerated Responses inbound top-level item *)
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","input":[|} ^ fetch_block ^ {|]}|})
    in
    check "xp responses item web_fetch -> anthropic native"
      (contains (xp_capture ())
         {|"type": "web_fetch_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_3"|}
       && contains (xp_capture ())
            {|"retrieved_at": "2026-12-02T03:04:05Z"|}
       && contains reply "ant hello");
    (* result path: upstream web_fetch_tool_result block
       surfaces source line + fetched text + content object
       as annotation / visible *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"web-fetch-probe"}]}|}
    in
    check "xp anthropic result web_fetch -> chat annotations"
      (contains reply
         "[Source: Fetch One (https://example.test/fetch-one)]"
       && contains reply "fetched page body"
       && contains reply {|"type":"web_fetch_result"|}
       && contains reply
            {|"retrieved_at":"2026-12-02T03:04:05Z"|}
       && contains reply {|"data":"fetched page body"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","input":"web-fetch-probe"}|}
    in
    check "xp anthropic result web_fetch -> responses annotations"
      (contains reply
         "[Source: Fetch One (https://example.test/fetch-one)]"
       && contains reply {|"annotations":[{|}
       && contains reply {|"type":"web_fetch_result"|}
       && contains reply
            {|"retrieved_at":"2026-12-02T03:04:05Z"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"web-fetch-error-probe"}]}|}
    in
    check "xp anthropic result web_fetch error -> chat visible"
      (contains reply "[Web fetch error: url_not_accessible]"
       && contains reply
            {|"type":"web_fetch_tool_result_error"|}
       && contains reply {|"error_code":"url_not_accessible"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"web-fetch-probe"}]}|}
    in
    check "xp chat result web_fetch -> anthropic visible"
      (contains reply
         "[Source: Fetch One (https://example.test/fetch-one)"
       && contains reply "retrieved_at: 2026-12-02"
       && contains reply "fetched page body"
       && contains reply "cite hello");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"web-fetch-probe"}]}|}
    in
    check "xp responses result web_fetch -> chat annotations"
      (contains reply
         "[Source: Fetch One (https://example.test/fetch-one)]"
       && contains reply {|"type":"web_fetch_result"|}
       && contains reply
            {|"retrieved_at":"2026-12-02T03:04:05Z"|}
       && contains reply "resp hello");
    (* stream path: content_block_start
       web_fetch_tool_result / chat delta part / responses
       output_item.done *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"web-fetch-probe"}]}|}
    in
    check "xp anthropic stream web_fetch -> chat annotations"
      (contains reply
         "[Source: Fetch One (https://example.test/fetch-one)]"
       && contains reply
            {|"annotations":[{"type":"web_fetch_result"|}
       && contains reply
            {|"retrieved_at":"2026-12-02T03:04:05Z"|}
       && contains reply "fetched page body"
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","stream":true,"input":"web-fetch-probe"}|}
    in
    check "xp anthropic stream web_fetch -> responses annotation"
      (contains reply "response.output_text.annotation.added"
       && contains reply {|"type":"web_fetch_result"|}
       && contains reply
            {|"retrieved_at":"2026-12-02T03:04:05Z"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":"web-fetch-probe"}]}|}
    in
    check "xp chat stream web_fetch -> anthropic visible"
      (contains reply
         "[Source: Fetch One (https://example.test/fetch-one)"
       && contains reply "retrieved_at: 2026-12-02"
       && contains reply "fetched page body"
       && contains reply "cite hello");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"web-fetch-probe"}]}|}
    in
    check "xp responses stream web_fetch -> chat annotations"
      (contains reply
         "[Source: Fetch One (https://example.test/fetch-one)]"
       && contains reply {|"type":"web_fetch_result"|}
       && contains reply
            {|"retrieved_at":"2026-12-02T03:04:05Z"|}
       && contains reply {|"content":"Hel"|});

    (* Anthropic code_execution_tool_result family blocks:
       content (code_execution_result /
       encrypted_code_execution_result {stdout or
       encrypted_stdout, stderr, return_code, content:
       output file references}, the bash_ spellings, a
       text_editor_code_execution view/create/str_replace
       result, or one *_tool_result_error {error_code})
       rides verbatim, the Anthropic emit restores block
       type/tool_use_id/content natively (also inside
       tool_result), Chat/Responses flatten to a result-line
       + stdout/stderr part carrying the content object
       verbatim as an annotation, Gemini reads it out
       visibly with every field shown, and result/stream
       blocks surface text + annotations *)
    let ce_block =
      {|{"type":"code_execution_tool_result","tool_use_id":"srvtoolu_6","cache_control":{"type":"ephemeral"},"content":{"type":"code_execution_result","stdout":"ce stdout","stderr":"ce warning","return_code":0,"content":[{"type":"code_execution_output","file_id":"file_ce1"}]}}|}
    in
    let ce_error_block =
      {|{"type":"code_execution_tool_result","tool_use_id":"srvtoolu_7","content":{"type":"code_execution_tool_result_error","error_code":"execution_time_exceeded"}}|}
    in
    let anthropic_ce =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"run it"},{"role":"assistant","content":[{"type":"text","text":"running"},|}
      ^ ce_block
      ^ {|,{"type":"text","text":"use it"}]}]}|}
    in
    let reply = post_path "a2c1" "/v1/messages" anthropic_ce in
    check "xp code_execution_tool_result -> chat annotations"
      (contains (a2c_capture ())
         "[Code execution result: return_code 0]"
       && contains (a2c_capture ()) "ce stdout"
       && contains (a2c_capture ()) "stderr: ce warning"
       && contains (a2c_capture ()) "[Output file: file_ce1]"
       && contains (a2c_capture ()) {|"annotations": [|}
       && contains (a2c_capture ())
            {|"type": "code_execution_result"|}
       && contains (a2c_capture ()) {|"stdout": "ce stdout"|}
       && contains (a2c_capture ()) {|"return_code": 0|}
       && contains (a2c_capture ()) {|"file_id": "file_ce1"|}
       && not (contains (a2c_capture ())
                 {|"type": "code_execution_tool_result"|})
       && contains reply "hello text");
    let reply = post_path "xpchatresp" "/v1/messages" anthropic_ce in
    check "xp code_execution_tool_result -> responses annotations"
      (contains (xp_capture ()) {|"type": "input_text"|}
       && contains (xp_capture ())
            "[Code execution result: return_code 0]"
       && contains (xp_capture ()) "ce stdout"
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ())
            {|"type": "code_execution_result"|}
       && contains (xp_capture ()) {|"file_id": "file_ce1"|}
       && not (contains (xp_capture ())
                 {|"type": "code_execution_tool_result"|})
       && contains reply "resp hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ ce_block
        ^ {|,{"type":"text","text":"use it"}]}]}|})
    in
    check "xp code_execution_tool_result -> anthropic native"
      (contains (xp_capture ())
         {|"type": "code_execution_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_6"|}
       && contains (xp_capture ())
            {|"type": "code_execution_result"|}
       && contains (xp_capture ()) {|"stdout": "ce stdout"|}
       && contains (xp_capture ()) {|"stderr": "ce warning"|}
       && contains (xp_capture ()) {|"return_code": 0|}
       && contains (xp_capture ())
            {|"type": "code_execution_output"|}
       && contains (xp_capture ()) {|"file_id": "file_ce1"|}
       && contains (xp_capture ()) {|"cache_control"|}
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "ant hello");
    let reply = post_path "xpgem1" "/v1/messages" anthropic_ce in
    check "xp code_execution_tool_result -> gemini visible"
      (contains (xp_capture ())
         "[Code execution result: return_code 0]"
       && contains (xp_capture ()) "ce stdout"
       && contains (xp_capture ()) "stderr: ce warning"
       && contains (xp_capture ()) "[Output file: file_ce1]"
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "gem hello");
    (* error shape on each wire *)
    let anthropic_ce_error =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[|}
      ^ ce_error_block ^ {|]}]}|}
    in
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ ce_error_block ^ {|]}]}|})
    in
    check "xp code_execution error -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "code_execution_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_7"|}
       && contains (xp_capture ())
            {|"type": "code_execution_tool_result_error"|}
       && contains (xp_capture ())
            {|"error_code": "execution_time_exceeded"|}
       && contains reply "ant hello");
    let reply = post_path "a2c1" "/v1/messages" anthropic_ce_error in
    check "xp code_execution error -> chat visible + annotation"
      (contains (a2c_capture ())
         "[Code execution error: execution_time_exceeded]"
       && contains (a2c_capture ())
            {|"type": "code_execution_tool_result_error"|}
       && contains (a2c_capture ())
            {|"error_code": "execution_time_exceeded"|}
       && contains reply "hello text");
    let reply =
      post_path "xpgem1" "/v1/messages" anthropic_ce_error
    in
    check "xp code_execution error -> gemini visible"
      (contains (xp_capture ())
         "[Code execution error: execution_time_exceeded]"
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "gem hello");
    (* tool_result-nested code_execution_tool_result *)
    let anthropic_tool_ce =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"run"},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_ce","name":"run","input":{}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_ce","content":[|}
      ^ ce_block ^ {|]}]}]}|}
    in
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_tool_ce
    in
    check "xp tool-result code_execution -> responses annotations"
      (contains (xp_capture ()) {|"type": "function_call_output"|}
       && contains (xp_capture ())
            "[Code execution result: return_code 0]"
       && contains (xp_capture ()) "ce stdout"
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ()) {|"file_id": "file_ce1"|}
       && contains reply "resp hello");
    let reply = post_path "a2c1" "/v1/messages" anthropic_tool_ce in
    check "xp tool-result code_execution -> chat visible"
      (contains (a2c_capture ()) {|"role": "tool"|}
       && contains (a2c_capture ())
            "[Code execution result: return_code 0]"
       && contains (a2c_capture ()) "ce stdout"
       && contains (a2c_capture ()) "[Output file: file_ce1]"
       && contains reply "hello text");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":"run"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_ce","type":"function","function":{"name":"run","arguments":"{}"}}]},{"role":"tool","tool_call_id":"call_ce","content":[|}
        ^ ce_block ^ {|]}]}|})
    in
    check "xp tool-result code_execution -> anthropic native"
      (contains (xp_capture ()) {|"type": "tool_result"|}
       && contains (xp_capture ())
            {|"type": "code_execution_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_6"|}
       && contains (xp_capture ()) {|"stdout": "ce stdout"|}
       && contains reply "ant hello");
    (* content absent still restores, no invented fields *)
    let empty_ce_block =
      {|{"type":"code_execution_tool_result","tool_use_id":"srvtoolu_0"}|}
    in
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ empty_ce_block ^ {|]}]}|})
    in
    check "xp empty code_execution -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "code_execution_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_0"|}
       && not (contains (xp_capture ()) {|"stdout"|})
       && not (contains (xp_capture ()) {|"content": { |})
       && contains reply "ant hello");
    (* encrypted result: encrypted_stdout verbatim visible *)
    let encrypted_ce_block =
      {|{"type":"code_execution_tool_result","tool_use_id":"srvtoolu_8","content":{"type":"encrypted_code_execution_result","encrypted_stdout":"enc-ce-1","stderr":"","return_code":0,"content":[]}}|}
    in
    let reply =
      post_path "xpgem1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[|}
        ^ encrypted_ce_block ^ {|]}]}|})
    in
    check "xp encrypted code_execution -> gemini visible"
      (contains (xp_capture ())
         "[Code execution result: return_code 0]"
       && contains (xp_capture ()) "encrypted_stdout: enc-ce-1"
       && contains reply "gem hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ encrypted_ce_block ^ {|]}]}|})
    in
    check "xp encrypted code_execution -> anthropic native"
      (contains (xp_capture ())
            {|"type": "encrypted_code_execution_result"|}
       && contains (xp_capture ())
            {|"encrypted_stdout": "enc-ce-1"|}
       && contains reply "ant hello");
    (* bash variant: block type restores, label follows *)
    let bash_ce_block =
      {|{"type":"bash_code_execution_tool_result","tool_use_id":"srvtoolu_9","content":{"type":"bash_code_execution_result","stdout":"bash out","stderr":"","return_code":2,"content":[{"type":"bash_code_execution_output","file_id":"file_bash1"}]}}|}
    in
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ bash_ce_block ^ {|]}]}|})
    in
    check "xp bash code_execution -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "bash_code_execution_tool_result"|}
       && contains (xp_capture ())
            {|"type": "bash_code_execution_result"|}
       && contains (xp_capture ()) {|"return_code": 2|}
       && contains (xp_capture ()) {|"file_id": "file_bash1"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[|}
        ^ bash_ce_block ^ {|]}]}|})
    in
    check "xp bash code_execution -> chat annotations"
      (contains (a2c_capture ())
         "[Bash code execution result: return_code 2]"
       && contains (a2c_capture ()) "bash out"
       && contains (a2c_capture ()) "[Output file: file_bash1]"
       && contains (a2c_capture ())
            {|"type": "bash_code_execution_result"|}
       && not (contains (a2c_capture ())
                 {|"type": "bash_code_execution_tool_result"|})
       && contains reply "hello text");
    (* text_editor variant: view result fields visible *)
    let editor_ce_block =
      {|{"type":"text_editor_code_execution_tool_result","tool_use_id":"srvtoolu_10","content":{"type":"text_editor_code_execution_view_result","file_type":"text","content":"editor line one\neditor line two","num_lines":2,"start_line":1,"total_lines":2}}|}
    in
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ editor_ce_block ^ {|]}]}|})
    in
    check "xp text_editor code_execution -> anthropic native"
      (contains (xp_capture ())
         {|"type": "text_editor_code_execution_tool_result"|}
       && contains (xp_capture ())
            {|"type": "text_editor_code_execution_view_result"|}
       && contains (xp_capture ()) {|"num_lines": 2|}
       && contains (xp_capture ()) "editor line one"
       && contains reply "ant hello");
    let reply =
      post_path "xpgem1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[|}
        ^ editor_ce_block ^ {|]}]}|})
    in
    check "xp text_editor code_execution -> gemini visible"
      (contains (xp_capture ())
         "[Text editor code execution result]"
       && contains (xp_capture ()) "file_type: text"
       && contains (xp_capture ()) "editor line one"
       && contains (xp_capture ()) "num_lines: 2"
       && contains (xp_capture ()) "total_lines: 2"
       && contains reply "gem hello");
    let editor_error_block =
      {|{"type":"text_editor_code_execution_tool_result","tool_use_id":"srvtoolu_11","content":{"type":"text_editor_code_execution_tool_result_error","error_code":"invalid_tool_input","error_message":"old_str not found"}}|}
    in
    let reply =
      post_path "a2c1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[|}
        ^ editor_error_block ^ {|]}]}|})
    in
    check "xp text_editor error -> chat visible + annotation"
      (contains (a2c_capture ())
         "[Text editor code execution error: invalid_tool_input: old_str not found]"
       && contains (a2c_capture ())
            {|"error_message": "old_str not found"|}
       && contains reply "hello text");
    (* tolerated Responses inbound top-level item *)
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","input":[|} ^ ce_block ^ {|]}|})
    in
    check "xp responses item code_execution -> anthropic native"
      (contains (xp_capture ())
         {|"type": "code_execution_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_6"|}
       && contains (xp_capture ()) {|"stdout": "ce stdout"|}
       && contains reply "ant hello");
    (* result path: upstream code_execution_tool_result
       block surfaces result line + stdout + content object
       as annotation / visible *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"code-execution-probe"}]}|}
    in
    check "xp anthropic result code_execution -> chat annotations"
      (contains reply "[Code execution result: return_code 0]"
       && contains reply "ce stdout"
       && contains reply {|"type":"code_execution_result"|}
       && contains reply {|"stdout":"ce stdout"|}
       && contains reply {|"file_id":"file_ce1"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","input":"code-execution-probe"}|}
    in
    check "xp anthropic result code_execution -> responses ann."
      (contains reply "[Code execution result: return_code 0]"
       && contains reply {|"annotations":[{|}
       && contains reply {|"type":"code_execution_result"|}
       && contains reply {|"file_id":"file_ce1"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"code-execution-error-probe"}]}|}
    in
    check "xp anthropic result code_execution error -> chat"
      (contains reply
         "[Code execution error: execution_time_exceeded]"
       && contains reply
            {|"type":"code_execution_tool_result_error"|}
       && contains reply
            {|"error_code":"execution_time_exceeded"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"code-execution-probe"}]}|}
    in
    check "xp chat result code_execution -> anthropic visible"
      (contains reply "[Code execution result: return_code 0]"
       && contains reply "ce stdout"
       && contains reply "[Output file: file_ce1]"
       && contains reply "cite hello");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"code-execution-probe"}]}|}
    in
    check "xp responses result code_execution -> chat annotations"
      (contains reply "[Code execution result: return_code 0]"
       && contains reply {|"type":"code_execution_result"|}
       && contains reply {|"file_id":"file_ce1"|}
       && contains reply "resp hello");
    (* stream path: content_block_start
       code_execution_tool_result / chat delta part /
       responses output_item.done *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"code-execution-probe"}]}|}
    in
    check "xp anthropic stream code_execution -> chat annotations"
      (contains reply "[Code execution result: return_code 0]"
       && contains reply
            {|"annotations":[{"type":"code_execution_result"|}
       && contains reply {|"file_id":"file_ce1"|}
       && contains reply "ce stdout"
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","stream":true,"input":"code-execution-probe"}|}
    in
    check "xp anthropic stream code_execution -> responses ann."
      (contains reply "response.output_text.annotation.added"
       && contains reply {|"type":"code_execution_result"|}
       && contains reply {|"file_id":"file_ce1"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":"code-execution-probe"}]}|}
    in
    check "xp chat stream code_execution -> anthropic visible"
      (contains reply "[Code execution result: return_code 0]"
       && contains reply "ce stdout"
       && contains reply "[Output file: file_ce1]"
       && contains reply "cite hello");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"code-execution-probe"}]}|}
    in
    check "xp responses stream code_execution -> chat annotations"
      (contains reply "[Code execution result: return_code 0]"
       && contains reply {|"type":"code_execution_result"|}
       && contains reply {|"file_id":"file_ce1"|}
       && contains reply {|"content":"Hel"|});

    (* Anthropic tool_search_tool_result blocks: content
       (tool_search_tool_search_result {tool_references:
       [{type:tool_reference, tool_name}]} or one
       tool_search_tool_result_error {error_code}) rides
       verbatim, the Anthropic emit restores
       tool_use_id/content natively (also inside
       tool_result), Chat/Responses flatten to a tool-name
       line carrying the content object verbatim as an
       annotation, Gemini reads the tool names out
       visibly, and result/stream blocks surface text +
       annotations *)
    let ts_block =
      {|{"type":"tool_search_tool_result","tool_use_id":"srvtoolu_12","cache_control":{"type":"ephemeral"},"content":{"type":"tool_search_tool_search_result","tool_references":[{"type":"tool_reference","tool_name":"get_weather"},{"type":"tool_reference","tool_name":"search_docs"}]}}|}
    in
    let ts_error_block =
      {|{"type":"tool_search_tool_result","tool_use_id":"srvtoolu_13","content":{"type":"tool_search_tool_result_error","error_code":"tool_search_unavailable"}}|}
    in
    let anthropic_ts =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"find tools"},{"role":"assistant","content":[{"type":"text","text":"searching"},|}
      ^ ts_block
      ^ {|,{"type":"text","text":"use them"}]}]}|}
    in
    let reply = post_path "a2c1" "/v1/messages" anthropic_ts in
    check "xp tool_search_tool_result -> chat annotations"
      (contains (a2c_capture ())
         "[Tool search result: get_weather, search_docs]"
       && contains (a2c_capture ()) {|"annotations": [|}
       && contains (a2c_capture ())
            {|"type": "tool_search_tool_search_result"|}
       && contains (a2c_capture ())
            {|"type": "tool_reference"|}
       && contains (a2c_capture ())
            {|"tool_name": "get_weather"|}
       && contains (a2c_capture ())
            {|"tool_name": "search_docs"|}
       && not (contains (a2c_capture ())
                 {|"type": "tool_search_tool_result"|})
       && contains reply "hello text");
    let reply = post_path "xpchatresp" "/v1/messages" anthropic_ts in
    check "xp tool_search_tool_result -> responses annotations"
      (contains (xp_capture ()) {|"type": "input_text"|}
       && contains (xp_capture ())
            "[Tool search result: get_weather, search_docs]"
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ())
            {|"type": "tool_search_tool_search_result"|}
       && contains (xp_capture ())
            {|"tool_name": "search_docs"|}
       && not (contains (xp_capture ())
                 {|"type": "tool_search_tool_result"|})
       && contains reply "resp hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ ts_block
        ^ {|,{"type":"text","text":"use them"}]}]}|})
    in
    check "xp tool_search_tool_result -> anthropic native"
      (contains (xp_capture ())
         {|"type": "tool_search_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_12"|}
       && contains (xp_capture ())
            {|"type": "tool_search_tool_search_result"|}
       && contains (xp_capture ())
            {|"type": "tool_reference"|}
       && contains (xp_capture ())
            {|"tool_name": "get_weather"|}
       && contains (xp_capture ())
            {|"tool_name": "search_docs"|}
       && contains (xp_capture ()) {|"cache_control"|}
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "ant hello");
    let reply = post_path "xpgem1" "/v1/messages" anthropic_ts in
    check "xp tool_search_tool_result -> gemini visible"
      (contains (xp_capture ())
         "[Tool search result: get_weather, search_docs]"
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "gem hello");
    (* unknown fields stay visible on gemini, verbatim in
       the annotation on chat *)
    let ts_extra_block =
      {|{"type":"tool_search_tool_result","tool_use_id":"srvtoolu_14","content":{"type":"tool_search_tool_search_result","note":"ts-note","tool_references":[{"type":"tool_reference","tool_name":"get_weather","rank":1}]}}|}
    in
    let reply =
      post_path "xpgem1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[|}
        ^ ts_extra_block ^ {|]}]}|})
    in
    check "xp tool_search unknown fields -> gemini visible"
      (contains (xp_capture ())
         "[Tool search result: get_weather]"
       && contains (xp_capture ()) "note:"
       && contains (xp_capture ()) "ts-note"
       && contains (xp_capture ()) {|\"rank\":1|}
       && contains reply "gem hello");
    (* error shape on each wire *)
    let anthropic_ts_error =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[|}
      ^ ts_error_block ^ {|]}]}|}
    in
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ ts_error_block ^ {|]}]}|})
    in
    check "xp tool_search error -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "tool_search_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_13"|}
       && contains (xp_capture ())
            {|"type": "tool_search_tool_result_error"|}
       && contains (xp_capture ())
            {|"error_code": "tool_search_unavailable"|}
       && contains reply "ant hello");
    let reply = post_path "a2c1" "/v1/messages" anthropic_ts_error in
    check "xp tool_search error -> chat visible + annotation"
      (contains (a2c_capture ())
         "[Tool search error: tool_search_unavailable]"
       && contains (a2c_capture ())
            {|"type": "tool_search_tool_result_error"|}
       && contains (a2c_capture ())
            {|"error_code": "tool_search_unavailable"|}
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_ts_error
    in
    check "xp tool_search error -> responses visible + ann."
      (contains (xp_capture ())
         "[Tool search error: tool_search_unavailable]"
       && contains (xp_capture ())
            {|"type": "tool_search_tool_result_error"|}
       && contains reply "resp hello");
    let reply =
      post_path "xpgem1" "/v1/messages" anthropic_ts_error
    in
    check "xp tool_search error -> gemini visible"
      (contains (xp_capture ())
         "[Tool search error: tool_search_unavailable]"
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "gem hello");
    (* tool_result-nested tool_search_tool_result *)
    let anthropic_tool_ts =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"find"},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_ts","name":"find","input":{}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_ts","content":[|}
      ^ ts_block ^ {|]}]}]}|}
    in
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_tool_ts
    in
    check "xp tool-result tool_search -> responses annotations"
      (contains (xp_capture ()) {|"type": "function_call_output"|}
       && contains (xp_capture ())
            "[Tool search result: get_weather, search_docs]"
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ())
            {|"tool_name": "search_docs"|}
       && contains reply "resp hello");
    let reply = post_path "a2c1" "/v1/messages" anthropic_tool_ts in
    check "xp tool-result tool_search -> chat visible"
      (contains (a2c_capture ()) {|"role": "tool"|}
       && contains (a2c_capture ())
            "[Tool search result: get_weather, search_docs]"
       && contains reply "hello text");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":"find"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_ts","type":"function","function":{"name":"find","arguments":"{}"}}]},{"role":"tool","tool_call_id":"call_ts","content":[|}
        ^ ts_block ^ {|]}]}|})
    in
    check "xp tool-result tool_search -> anthropic native"
      (contains (xp_capture ()) {|"type": "tool_result"|}
       && contains (xp_capture ())
            {|"type": "tool_search_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_12"|}
       && contains (xp_capture ())
            {|"tool_name": "get_weather"|}
       && contains reply "ant hello");
    (* content absent still restores, no invented fields *)
    let empty_ts_block =
      {|{"type":"tool_search_tool_result","tool_use_id":"srvtoolu_0"}|}
    in
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ empty_ts_block ^ {|]}]}|})
    in
    check "xp empty tool_search -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "tool_search_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_0"|}
       && not (contains (xp_capture ()) {|"tool_references"|})
       && not (contains (xp_capture ()) {|"content": { |})
       && contains reply "ant hello");
    (* empty tool_references still surfaces, annotation kept *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[{"type":"tool_search_tool_result","tool_use_id":"srvtoolu_15","content":{"type":"tool_search_tool_search_result","tool_references":[]}}]}]}|}
    in
    check "xp empty tool_references -> chat visible + annotation"
      (contains (a2c_capture ()) "[Tool search result]"
       && contains (a2c_capture ())
            {|"type": "tool_search_tool_search_result"|}
       && contains reply "hello text");
    (* tolerated Responses inbound top-level item *)
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","input":[|} ^ ts_block ^ {|]}|})
    in
    check "xp responses item tool_search -> anthropic native"
      (contains (xp_capture ())
         {|"type": "tool_search_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_12"|}
       && contains (xp_capture ())
            {|"tool_name": "search_docs"|}
       && contains reply "ant hello");
    (* result path: upstream tool_search_tool_result block
       surfaces tool-name line + content object as
       annotation / visible *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"tool-search-probe"}]}|}
    in
    check "xp anthropic result tool_search -> chat annotations"
      (contains reply
         "[Tool search result: get_weather, search_docs]"
       && contains reply {|"type":"tool_search_tool_search_result"|}
       && contains reply {|"tool_name":"get_weather"|}
       && contains reply {|"tool_name":"search_docs"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","input":"tool-search-probe"}|}
    in
    check "xp anthropic result tool_search -> responses ann."
      (contains reply
         "[Tool search result: get_weather, search_docs]"
       && contains reply {|"annotations":[{|}
       && contains reply {|"type":"tool_search_tool_search_result"|}
       && contains reply {|"tool_name":"search_docs"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"tool-search-error-probe"}]}|}
    in
    check "xp anthropic result tool_search error -> chat"
      (contains reply
         "[Tool search error: tool_search_unavailable]"
       && contains reply
            {|"type":"tool_search_tool_result_error"|}
       && contains reply
            {|"error_code":"tool_search_unavailable"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"tool-search-probe"}]}|}
    in
    check "xp chat result tool_search -> anthropic visible"
      (contains reply
         "[Tool search result: get_weather, search_docs]"
       && contains reply "cite hello");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"tool-search-probe"}]}|}
    in
    check "xp responses result tool_search -> chat annotations"
      (contains reply
         "[Tool search result: get_weather, search_docs]"
       && contains reply {|"type":"tool_search_tool_search_result"|}
       && contains reply {|"tool_name":"search_docs"|}
       && contains reply "resp hello");
    (* stream path: content_block_start
       tool_search_tool_result / chat delta part /
       responses output_item.done *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"tool-search-probe"}]}|}
    in
    check "xp anthropic stream tool_search -> chat annotations"
      (contains reply
         "[Tool search result: get_weather, search_docs]"
       && contains reply
            {|"annotations":[{"type":"tool_search_tool_search_result"|}
       && contains reply {|"tool_name":"search_docs"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","stream":true,"input":"tool-search-probe"}|}
    in
    check "xp anthropic stream tool_search -> responses ann."
      (contains reply "response.output_text.annotation.added"
       && contains reply {|"type":"tool_search_tool_search_result"|}
       && contains reply {|"tool_name":"search_docs"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":"tool-search-probe"}]}|}
    in
    check "xp chat stream tool_search -> anthropic visible"
      (contains reply
         "[Tool search result: get_weather, search_docs]"
       && contains reply "cite hello");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"tool-search-probe"}]}|}
    in
    check "xp responses stream tool_search -> chat annotations"
      (contains reply
         "[Tool search result: get_weather, search_docs]"
       && contains reply {|"type":"tool_search_tool_search_result"|}
       && contains reply {|"tool_name":"search_docs"|}
       && contains reply {|"content":"Hel"|});

    (* Anthropic advisor_tool_result blocks: content (one
       advisor_result {text} or advisor_redacted_result
       {encrypted_content}, either possibly carrying
       stop_reason, or one advisor_tool_result_error
       {error_code}) rides verbatim, the Anthropic emit
       restores tool_use_id/content natively (also inside
       tool_result), Chat/Responses flatten to an advisor
       line carrying the content object verbatim as an
       annotation, Gemini reads the advice /
       encrypted_content / stop_reason out visibly, and
       result/stream blocks surface text + annotations.
       Other server tool results are not carried yet *)
    let adv_block =
      {|{"type":"advisor_tool_result","tool_use_id":"srvtoolu_16","cache_control":{"type":"ephemeral"},"content":{"type":"advisor_result","text":"advise: split the work","stop_reason":"end_turn"}}|}
    in
    let adv_redacted_block =
      {|{"type":"advisor_tool_result","tool_use_id":"srvtoolu_17","content":{"type":"advisor_redacted_result","encrypted_content":"enc-adv-blob","stop_reason":"max_tokens"}}|}
    in
    let adv_error_block =
      {|{"type":"advisor_tool_result","tool_use_id":"srvtoolu_18","content":{"type":"advisor_tool_result_error","error_code":"overloaded"}}|}
    in
    let anthropic_adv =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"plan it"},{"role":"assistant","content":[{"type":"text","text":"asking"},|}
      ^ adv_block
      ^ {|,{"type":"text","text":"following"}]}]}|}
    in
    let reply = post_path "a2c1" "/v1/messages" anthropic_adv in
    check "xp advisor_tool_result -> chat annotations"
      (contains (a2c_capture ()) "[Advisor result]"
       && contains (a2c_capture ()) "advise: split the work"
       && contains (a2c_capture ()) {|"annotations": [|}
       && contains (a2c_capture ())
            {|"type": "advisor_result"|}
       && contains (a2c_capture ())
            {|"text": "advise: split the work"|}
       && contains (a2c_capture ())
            {|"stop_reason": "end_turn"|}
       && not (contains (a2c_capture ())
                 {|"type": "advisor_tool_result"|})
       && contains reply "hello text");
    let reply = post_path "xpchatresp" "/v1/messages" anthropic_adv in
    check "xp advisor_tool_result -> responses annotations"
      (contains (xp_capture ()) {|"type": "input_text"|}
       && contains (xp_capture ()) "[Advisor result]"
       && contains (xp_capture ()) "advise: split the work"
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ())
            {|"type": "advisor_result"|}
       && contains (xp_capture ())
            {|"stop_reason": "end_turn"|}
       && not (contains (xp_capture ())
                 {|"type": "advisor_tool_result"|})
       && contains reply "resp hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ adv_block
        ^ {|,{"type":"text","text":"following"}]}]}|})
    in
    check "xp advisor_tool_result -> anthropic native"
      (contains (xp_capture ())
         {|"type": "advisor_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_16"|}
       && contains (xp_capture ())
            {|"type": "advisor_result"|}
       && contains (xp_capture ())
            {|"text": "advise: split the work"|}
       && contains (xp_capture ())
            {|"stop_reason": "end_turn"|}
       && contains (xp_capture ()) {|"cache_control"|}
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "ant hello");
    let reply = post_path "xpgem1" "/v1/messages" anthropic_adv in
    check "xp advisor_tool_result -> gemini visible"
      (contains (xp_capture ()) "[Advisor result]"
       && contains (xp_capture ()) "advise: split the work"
       && contains (xp_capture ()) "stop_reason"
       && contains (xp_capture ()) "end_turn"
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "gem hello");
    (* redacted variant: encrypted_content rides the
       annotation / native restore / visible form *)
    let anthropic_adv_redacted =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[|}
      ^ adv_redacted_block ^ {|]}]}|}
    in
    let reply =
      post_path "a2c1" "/v1/messages" anthropic_adv_redacted
    in
    check "xp advisor redacted -> chat visible + annotation"
      (contains (a2c_capture ()) "[Advisor result (redacted)]"
       && contains (a2c_capture ())
            {|"type": "advisor_redacted_result"|}
       && contains (a2c_capture ())
            {|"encrypted_content": "enc-adv-blob"|}
       && contains (a2c_capture ())
            {|"stop_reason": "max_tokens"|}
       && contains reply "hello text");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ adv_redacted_block ^ {|]}]}|})
    in
    check "xp advisor redacted -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "advisor_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_17"|}
       && contains (xp_capture ())
            {|"type": "advisor_redacted_result"|}
       && contains (xp_capture ())
            {|"encrypted_content": "enc-adv-blob"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpgem1" "/v1/messages" anthropic_adv_redacted
    in
    check "xp advisor redacted -> gemini visible"
      (contains (xp_capture ()) "[Advisor result (redacted)]"
       && contains (xp_capture ()) "encrypted_content"
       && contains (xp_capture ()) "enc-adv-blob"
       && contains (xp_capture ()) "max_tokens"
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "gem hello");
    (* unknown fields stay visible on gemini, verbatim in
       the annotation on chat *)
    let adv_extra_block =
      {|{"type":"advisor_tool_result","tool_use_id":"srvtoolu_19","content":{"type":"advisor_result","text":"advise: split the work","note":"adv-note"}}|}
    in
    let reply =
      post_path "xpgem1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[|}
        ^ adv_extra_block ^ {|]}]}|})
    in
    check "xp advisor unknown fields -> gemini visible"
      (contains (xp_capture ()) "[Advisor result]"
       && contains (xp_capture ()) "advise: split the work"
       && contains (xp_capture ()) "note:"
       && contains (xp_capture ()) "adv-note"
       && contains reply "gem hello");
    (* error shape on each wire *)
    let anthropic_adv_error =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[|}
      ^ adv_error_block ^ {|]}]}|}
    in
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ adv_error_block ^ {|]}]}|})
    in
    check "xp advisor error -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "advisor_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_18"|}
       && contains (xp_capture ())
            {|"type": "advisor_tool_result_error"|}
       && contains (xp_capture ())
            {|"error_code": "overloaded"|}
       && contains reply "ant hello");
    let reply = post_path "a2c1" "/v1/messages" anthropic_adv_error in
    check "xp advisor error -> chat visible + annotation"
      (contains (a2c_capture ()) "[Advisor error: overloaded]"
       && contains (a2c_capture ())
            {|"type": "advisor_tool_result_error"|}
       && contains (a2c_capture ())
            {|"error_code": "overloaded"|}
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_adv_error
    in
    check "xp advisor error -> responses visible + ann."
      (contains (xp_capture ()) "[Advisor error: overloaded]"
       && contains (xp_capture ())
            {|"type": "advisor_tool_result_error"|}
       && contains reply "resp hello");
    let reply =
      post_path "xpgem1" "/v1/messages" anthropic_adv_error
    in
    check "xp advisor error -> gemini visible"
      (contains (xp_capture ()) "[Advisor error: overloaded]"
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "gem hello");
    (* tool_result-nested advisor_tool_result *)
    let anthropic_tool_adv =
      {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"plan"},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_adv","name":"plan","input":{}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_adv","content":[|}
      ^ adv_block ^ {|]}]}]}|}
    in
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_tool_adv
    in
    check "xp tool-result advisor -> responses annotations"
      (contains (xp_capture ()) {|"type": "function_call_output"|}
       && contains (xp_capture ()) "[Advisor result]"
       && contains (xp_capture ()) "advise: split the work"
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ())
            {|"type": "advisor_result"|}
       && contains reply "resp hello");
    let reply = post_path "a2c1" "/v1/messages" anthropic_tool_adv in
    check "xp tool-result advisor -> chat visible"
      (contains (a2c_capture ()) {|"role": "tool"|}
       && contains (a2c_capture ()) "[Advisor result]"
       && contains (a2c_capture ()) "advise: split the work"
       && contains reply "hello text");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":"plan"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_adv","type":"function","function":{"name":"plan","arguments":"{}"}}]},{"role":"tool","tool_call_id":"call_adv","content":[|}
        ^ adv_block ^ {|]}]}|})
    in
    check "xp tool-result advisor -> anthropic native"
      (contains (xp_capture ()) {|"type": "tool_result"|}
       && contains (xp_capture ())
            {|"type": "advisor_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_16"|}
       && contains (xp_capture ())
            {|"text": "advise: split the work"|}
       && contains reply "ant hello");
    (* content absent still restores, no invented fields *)
    let empty_adv_block =
      {|{"type":"advisor_tool_result","tool_use_id":"srvtoolu_20"}|}
    in
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ empty_adv_block ^ {|]}]}|})
    in
    check "xp empty advisor -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "advisor_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_20"|}
       && not (contains (xp_capture ()) {|"advisor_result"|})
       && not (contains (xp_capture ()) {|"content": { |})
       && contains reply "ant hello");
    (* empty advice text still surfaces, annotation kept *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"assistant","content":[{"type":"advisor_tool_result","tool_use_id":"srvtoolu_21","content":{"type":"advisor_result","text":""}}]}]}|}
    in
    check "xp empty advisor text -> chat visible + annotation"
      (contains (a2c_capture ()) "[Advisor result]"
       && contains (a2c_capture ())
            {|"type": "advisor_result"|}
       && contains reply "hello text");
    (* tolerated Responses inbound top-level item *)
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","input":[|} ^ adv_block ^ {|]}|})
    in
    check "xp responses item advisor -> anthropic native"
      (contains (xp_capture ())
         {|"type": "advisor_tool_result"|}
       && contains (xp_capture ())
            {|"tool_use_id": "srvtoolu_16"|}
       && contains (xp_capture ())
            {|"text": "advise: split the work"|}
       && contains reply "ant hello");
    (* result path: upstream advisor_tool_result block
       surfaces advisor line + content object as
       annotation / visible *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"advisor-probe"}]}|}
    in
    check "xp anthropic result advisor -> chat annotations"
      (contains reply "[Advisor result]"
       && contains reply "advise: split the work"
       && contains reply {|"type":"advisor_result"|}
       && contains reply {|"stop_reason":"end_turn"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","input":"advisor-probe"}|}
    in
    check "xp anthropic result advisor -> responses ann."
      (contains reply "[Advisor result]"
       && contains reply "advise: split the work"
       && contains reply {|"annotations":[{|}
       && contains reply {|"type":"advisor_result"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"advisor-error-probe"}]}|}
    in
    check "xp anthropic result advisor error -> chat"
      (contains reply "[Advisor error: overloaded]"
       && contains reply
            {|"type":"advisor_tool_result_error"|}
       && contains reply {|"error_code":"overloaded"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"advisor-probe"}]}|}
    in
    check "xp chat result advisor -> anthropic visible"
      (contains reply "[Advisor result]"
       && contains reply "advise: split the work"
       && contains reply "cite hello");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"advisor-probe"}]}|}
    in
    check "xp responses result advisor -> chat annotations"
      (contains reply "[Advisor result]"
       && contains reply "advise: split the work"
       && contains reply {|"type":"advisor_result"|}
       && contains reply "resp hello");
    (* stream path: content_block_start
       advisor_tool_result (arrives fully formed, no
       deltas) / chat delta part / responses
       output_item.done *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"advisor-probe"}]}|}
    in
    check "xp anthropic stream advisor -> chat annotations"
      (contains reply "[Advisor result]"
       && contains reply "advise: split the work"
       && contains reply
            {|"annotations":[{"type":"advisor_result"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","stream":true,"input":"advisor-probe"}|}
    in
    check "xp anthropic stream advisor -> responses ann."
      (contains reply "response.output_text.annotation.added"
       && contains reply {|"type":"advisor_result"|}
       && contains reply "advise: split the work"
       && contains reply "ant hello");
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":"advisor-probe"}]}|}
    in
    check "xp chat stream advisor -> anthropic visible"
      (contains reply "[Advisor result]"
       && contains reply "advise: split the work"
       && contains reply "cite hello");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"advisor-probe"}]}|}
    in
    check "xp responses stream advisor -> chat annotations"
      (contains reply "[Advisor result]"
       && contains reply "advise: split the work"
       && contains reply {|"type":"advisor_result"|}
       && contains reply {|"content":"Hel"|});

    (* Anthropic memory tool (type memory_20250818, name
       memory): client-side, no dedicated result block --
       an ordinary tool_use named memory carrying one
       command object (view/create/str_replace/insert/
       delete/rename over /memories paths) and an ordinary
       tool_result back (string or text/image content,
       is_error on failure). Those blocks ride the generic
       tool paths; the definition is what must survive:
       Chat/Responses/Gemini get the equivalent function
       declaration (six commands + fields, not empty
       parameters), the Anthropic emit restores
       memory_20250818 verbatim (cache_control included),
       a function declaration matching the synthesised
       schema is recognised on re-entry, and a custom tool
       merely named memory is never rewritten *)
    let mem_schema =
      {|{"type":"object","properties":{"command":{"type":"string","enum":["view","create","str_replace","insert","delete","rename"]},"path":{"type":"string","description":"Path under /memories"},"view_range":{"type":"array","items":{"type":"integer"},"description":"[start_line, end_line] for view; end_line -1 means to end of file"},"file_text":{"type":"string","description":"File contents for create"},"old_str":{"type":"string","description":"Exact text to replace for str_replace"},"new_str":{"type":"string","description":"Replacement text for str_replace; omit to delete old_str"},"insert_line":{"type":"integer","description":"Insert after this line (0 = start of file)"},"insert_text":{"type":"string","description":"Text to insert for insert"},"old_path":{"type":"string","description":"Source path for rename"},"new_path":{"type":"string","description":"Destination path for rename"}},"required":["command"]}|}
    in
    let anthropic_mem =
      {|{"model":"m1","max_tokens":64,"tools":[{"type":"memory_20250818","name":"memory","cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":"remember this"},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_mem0","name":"memory","input":{"command":"create","path":"/memories/notes.txt","file_text":"remember this"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_mem0","content":"File created successfully at: /memories/notes.txt"}]},{"role":"user","content":"continue"}]}|}
    in
    let reply = post_path "a2c1" "/v1/messages" anthropic_mem in
    check "xp memory tool -> chat function declaration"
      (contains (a2c_capture ()) {|"name": "memory"|}
       && contains (a2c_capture ()) "Memory tool: store"
       && contains (a2c_capture ()) {|"str_replace"|}
       && contains (a2c_capture ()) {|"view_range"|}
       && contains (a2c_capture ()) {|"old_path"|}
       && not
            (contains (a2c_capture ()) "memory_20250818")
       && contains (a2c_capture ()) {|\"command\":\"create\"|}
       && contains (a2c_capture ())
            "File created successfully at: /memories/notes.txt"
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_mem
    in
    check "xp memory tool -> responses function declaration"
      (contains (xp_capture ()) {|"name": "memory"|}
       && contains (xp_capture ()) "Memory tool: store"
       && contains (xp_capture ()) {|"str_replace"|}
       && contains (xp_capture ()) {|"insert_line"|}
       && not (contains (xp_capture ()) "memory_20250818")
       && contains (xp_capture ())
            {|"type": "function_call"|}
       && contains (xp_capture ()) {|\"command\":\"create\"|}
       && contains (xp_capture ())
            "File created successfully at: /memories/notes.txt"
       && contains reply "resp hello");
    let reply = post_path "xpgem1" "/v1/messages" anthropic_mem in
    check "xp memory tool -> gemini function declaration"
      (contains (xp_capture ()) {|"functionDeclarations"|}
       && contains (xp_capture ()) {|"name": "memory"|}
       && contains (xp_capture ()) "Memory tool: store"
       && contains (xp_capture ()) {|"rename"|}
       && contains (xp_capture ()) {|"new_path"|}
       && not (contains (xp_capture ()) "memory_20250818")
       && contains (xp_capture ()) {|"functionCall"|}
       && contains (xp_capture ()) {|"command": "create"|}
       && contains (xp_capture ()) {|"functionResponse"|}
       && contains (xp_capture ())
            "File created successfully at: /memories/notes.txt"
       && contains reply "gem hello");
    (* function form re-entry restores the native
       definition, history blocks untouched *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"memory","description":"Memory tool","parameters":|}
        ^ mem_schema
        ^ {|}}],"messages":[{"role":"user","content":"remember"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_mem0","type":"function","function":{"name":"memory","arguments":"{\"command\":\"create\",\"path\":\"/memories/notes.txt\",\"file_text\":\"remember this\"}"}}]},{"role":"tool","tool_call_id":"call_mem0","content":"File created successfully at: /memories/notes.txt"}]}|})
    in
    check "xp memory function -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "memory_20250818"|}
       && contains (xp_capture ()) {|"name": "memory"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) {|"type": "tool_use"|}
       && contains (xp_capture ()) {|"command": "create"|}
       && contains (xp_capture ())
            "File created successfully at: /memories/notes.txt"
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","tools":[{"type":"function","name":"memory","description":"Memory tool","parameters":|}
        ^ mem_schema
        ^ {|}],"input":[{"type":"message","role":"user","content":"remember"},{"type":"function_call","call_id":"call_mem0","name":"memory","arguments":"{\"command\":\"view\",\"path\":\"/memories\"}"},{"type":"function_call_output","call_id":"call_mem0","output":"4.0K\t/memories"}]}|})
    in
    check "xp memory responses fn -> anthropic native"
      (contains (xp_capture ())
         {|"type": "memory_20250818"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) {|"command": "view"|}
       && contains reply "ant hello");
    (* tolerated Anthropic definition on a Chat request
       restores verbatim, cache_control included *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"memory_20250818","name":"memory","cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":"remember"}]}|}
    in
    check "xp memory definition verbatim -> anthropic"
      (contains (xp_capture ())
         {|"type": "memory_20250818"|}
       && contains (xp_capture ()) {|"cache_control"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* a custom tool merely named memory keeps its own
       description/schema on every wire *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"memory","description":"custom recall","parameters":{"type":"object","properties":{"query":{"type":"string"}}}}}],"messages":[{"role":"user","content":"recall"}]}|}
    in
    check "xp custom memory tool -> anthropic stays custom"
      (not (contains (xp_capture ()) "memory_20250818")
       && contains (xp_capture ()) "custom recall"
       && contains (xp_capture ()) {|"input_schema"|}
       && contains (xp_capture ()) {|"query"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"name":"memory","description":"custom recall","input_schema":{"type":"object","properties":{"query":{"type":"string"}}}}],"messages":[{"role":"user","content":"recall"}]}|}
    in
    check "xp custom memory tool -> chat stays custom"
      (contains (a2c_capture ()) "custom recall"
       && contains (a2c_capture ()) {|"query"|}
       && not (contains (a2c_capture ()) {|"str_replace"|})
       && contains reply "hello text");
    (* error tool_result with image content (view of an
       image file / missing path) stays visible *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"memory_20250818","name":"memory"}],"messages":[{"role":"assistant","content":[{"type":"tool_use","id":"toolu_mem0","name":"memory","input":{"command":"view","path":"/memories/pic.png"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_mem0","is_error":true,"content":[{"type":"text","text":"The path /memories/pic.png does not exist."},{"type":"image","source":{"type":"base64","media_type":"image/png","data":"aGVsbG8="}}]}]}]}|}
    in
    check "xp memory error+image tool_result -> chat visible"
      (contains (a2c_capture ())
         "The path /memories/pic.png does not exist."
       && contains (a2c_capture ())
            "data:image/png;base64,aGVsbG8="
       && contains reply "hello text");
    (* same-protocol Anthropic passthrough is verbatim *)
    let reply = post_messages "ant1" anthropic_mem in
    check "xp memory tool anthropic passthrough verbatim"
      (reply = anthropic_mem);
    (* result path: upstream memory tool_use surfaces as a
       memory function call / tool_use with the command
       object intact *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"memory-result-probe"}]}|}
    in
    check "xp anthropic result memory -> chat tool call"
      (contains reply {|"name":"memory"|}
       && contains reply {|\"command\":\"view\"|}
       && contains reply "/memories"
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","input":"memory-result-probe"}|}
    in
    check "xp anthropic result memory -> responses call"
      (contains reply {|"type":"function_call"|}
       && contains reply {|"name":"memory"|}
       && contains reply {|\"command\":\"view\"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"memory-result-probe"}]}|}
    in
    check "xp chat result memory -> anthropic tool_use"
      (contains reply {|"type":"tool_use"|}
       && contains reply {|"name":"memory"|}
       && contains reply {|"command":"create"|}
       && contains reply "/memories/notes.txt"
       && contains reply "hello text");
    (* stream path: input_json_delta fragments assemble
       into the memory command on both wires *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"memory-result-probe"}]}|}
    in
    check "xp anthropic stream memory -> chat fragments"
      (contains reply {|"name":"memory"|}
       && contains reply {|\"command\":\"view\",\"path\":\"/memor|}
       && contains reply {|ies\"}|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":"memory-result-probe"}]}|}
    in
    check "xp chat stream memory -> anthropic fragments"
      (contains reply {|"type":"tool_use"|}
       && contains reply {|"name":"memory"|}
       && contains reply "input_json_delta"
       && contains reply {|\"command\":\"create\"|}
       && contains reply "/memories/notes.txt");


    (* Anthropic bash tool (type bash_20250124, name
       bash): client-side, schema-less, no beta header --
       an ordinary tool_use named bash carrying {command}
       (or {restart:true} to restart the persistent
       session) and an ordinary tool_result back. Those
       blocks ride the generic tool paths; the definition
       is what must survive: Chat/Responses/Gemini get the
       equivalent function declaration (command + restart,
       not empty parameters), the Anthropic emit restores
       bash_20250124 verbatim (cache_control included), a
       function declaration matching the synthesised schema
       is recognised on re-entry, and a custom tool merely
       named bash is never rewritten *)
    let bash_schema =
      {|{"type":"object","properties":{"command":{"type":"string","description":"The bash command to run; required unless restart is true"},"restart":{"type":"boolean","description":"Set to true to restart the bash session"}}}|}
    in
    let anthropic_bash =
      {|{"model":"m1","max_tokens":64,"tools":[{"type":"bash_20250124","name":"bash","cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":"list files"},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_bash0","name":"bash","input":{"command":"ls -la"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_bash0","content":"file-a.txt file-b.txt"}]},{"role":"user","content":"continue"}]}|}
    in
    let reply = post_path "a2c1" "/v1/messages" anthropic_bash in
    check "xp bash tool -> chat function declaration"
      (contains (a2c_capture ()) {|"name": "bash"|}
       && contains (a2c_capture ()) "persistent bash session"
       && contains (a2c_capture ()) {|"command"|}
       && contains (a2c_capture ()) {|"restart"|}
       && contains (a2c_capture ()) {|"type": "boolean"|}
       && not (contains (a2c_capture ()) "bash_20250124")
       && contains (a2c_capture ()) {|\"command\":\"ls -la\"|}
       && contains (a2c_capture ()) "file-a.txt file-b.txt"
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_bash
    in
    check "xp bash tool -> responses function declaration"
      (contains (xp_capture ()) {|"name": "bash"|}
       && contains (xp_capture ()) "persistent bash session"
       && contains (xp_capture ()) {|"restart"|}
       && not (contains (xp_capture ()) "bash_20250124")
       && contains (xp_capture ()) {|"type": "function_call"|}
       && contains (xp_capture ()) {|\"command\":\"ls -la\"|}
       && contains (xp_capture ()) "file-a.txt file-b.txt"
       && contains reply "resp hello");
    let reply = post_path "xpgem1" "/v1/messages" anthropic_bash in
    check "xp bash tool -> gemini function declaration"
      (contains (xp_capture ()) {|"functionDeclarations"|}
       && contains (xp_capture ()) {|"name": "bash"|}
       && contains (xp_capture ()) "persistent bash session"
       && contains (xp_capture ()) {|"restart"|}
       && not (contains (xp_capture ()) "bash_20250124")
       && contains (xp_capture ()) {|"functionCall"|}
       && contains (xp_capture ()) {|"command": "ls -la"|}
       && contains (xp_capture ()) {|"functionResponse"|}
       && contains (xp_capture ()) "file-a.txt file-b.txt"
       && contains reply "gem hello");
    (* function form re-entry restores the native
       definition, history blocks untouched *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"bash","description":"Bash tool","parameters":|}
        ^ bash_schema
        ^ {|}}],"messages":[{"role":"user","content":"list files"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_bash0","type":"function","function":{"name":"bash","arguments":"{\"command\":\"ls -la\"}"}}]},{"role":"tool","tool_call_id":"call_bash0","content":"file-a.txt file-b.txt"}]}|})
    in
    check "xp bash function -> anthropic native restore"
      (contains (xp_capture ()) {|"type": "bash_20250124"|}
       && contains (xp_capture ()) {|"name": "bash"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) {|"type": "tool_use"|}
       && contains (xp_capture ()) {|"command": "ls -la"|}
       && contains (xp_capture ()) "file-a.txt file-b.txt"
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","tools":[{"type":"function","name":"bash","description":"Bash tool","parameters":|}
        ^ bash_schema
        ^ {|}],"input":[{"type":"message","role":"user","content":"list files"},{"type":"function_call","call_id":"call_bash0","name":"bash","arguments":"{\"restart\":true}"},{"type":"function_call_output","call_id":"call_bash0","output":"bash session restarted"}]}|})
    in
    check "xp bash responses fn -> anthropic native"
      (contains (xp_capture ()) {|"type": "bash_20250124"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) {|"restart": true|}
       && contains (xp_capture ()) "bash session restarted"
       && contains reply "ant hello");
    (* tolerated Anthropic definition on a Chat request
       restores verbatim, cache_control included *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"bash_20250124","name":"bash","cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":"list files"}]}|}
    in
    check "xp bash definition verbatim -> anthropic"
      (contains (xp_capture ()) {|"type": "bash_20250124"|}
       && contains (xp_capture ()) {|"cache_control"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* a custom tool merely named bash keeps its own
       description/schema on every wire *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"bash","description":"custom shell","parameters":{"type":"object","properties":{"script":{"type":"string"}}}}}],"messages":[{"role":"user","content":"run it"}]}|}
    in
    check "xp custom bash tool -> anthropic stays custom"
      (not (contains (xp_capture ()) "bash_20250124")
       && contains (xp_capture ()) "custom shell"
       && contains (xp_capture ()) {|"input_schema"|}
       && contains (xp_capture ()) {|"script"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"name":"bash","description":"custom shell","input_schema":{"type":"object","properties":{"script":{"type":"string"}}}}],"messages":[{"role":"user","content":"run it"}]}|}
    in
    check "xp custom bash tool -> chat stays custom"
      (contains (a2c_capture ()) "custom shell"
       && contains (a2c_capture ()) {|"script"|}
       && not (contains (a2c_capture ()) {|"restart"|})
       && contains reply "hello text");
    (* near-miss schema (command only, no restart) is not
       the synthesised declaration and stays custom *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"bash","description":"run a command","parameters":{"type":"object","properties":{"command":{"type":"string","description":"The bash command to run; required unless restart is true"}}}}}],"messages":[{"role":"user","content":"run it"}]}|}
    in
    check "xp near-miss bash schema -> anthropic custom"
      (not (contains (xp_capture ()) "bash_20250124")
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* versioned type under a wrong name is not the bash
       tool and gets no synthesised declaration *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"bash_20250124","name":"shell"}],"messages":[{"role":"user","content":"run it"}]}|}
    in
    check "xp bash type wrong name -> chat not synthesised"
      (contains (a2c_capture ()) {|"name": "shell"|}
       && not (contains (a2c_capture ()) {|"restart"|})
       && not (contains (a2c_capture ()) "persistent bash")
       && contains reply "hello text");
    (* restart call and error tool_result stay visible *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"bash_20250124","name":"bash"}],"messages":[{"role":"assistant","content":[{"type":"tool_use","id":"toolu_bash0","name":"bash","input":{"restart":true}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_bash0","content":"bash session restarted"}]},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_bash1","name":"bash","input":{"command":"frobnicate"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_bash1","is_error":true,"content":"bash: frobnicate: command not found"}]}]}|}
    in
    check "xp bash restart+error tool_result -> chat visible"
      (contains (a2c_capture ()) {|\"restart\":true|}
       && contains (a2c_capture ()) "bash session restarted"
       && contains (a2c_capture ())
            "bash: frobnicate: command not found"
       && contains reply "hello text");
    (* empty tools list crosses cleanly, no declaration
       invented *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[],"messages":[{"role":"user","content":"hi"}]}|}
    in
    check "xp empty tools -> chat clean"
      (not (contains (a2c_capture ()) "persistent bash")
       && contains reply "hello text");
    (* nameless / empty-name tool entries are dropped,
       not crashed on, on both wires *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"bash_20250124"},{"name":""}],"messages":[{"role":"user","content":"hi"}]}|}
    in
    check "xp nameless tool entries -> chat dropped"
      (not (contains (a2c_capture ()) "persistent bash")
       && contains reply "hello text");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{}},{"type":"bash_20250124"}],"messages":[{"role":"user","content":"hi"}]}|}
    in
    check "xp nameless tool entries -> anthropic dropped"
      (not (contains (xp_capture ()) "bash_20250124")
       && contains reply "ant hello");
    (* same-protocol Anthropic passthrough is verbatim *)
    let reply = post_messages "ant1" anthropic_bash in
    check "xp bash tool anthropic passthrough verbatim"
      (reply = anthropic_bash);
    (* result path: upstream bash tool_use surfaces as a
       bash function call / tool_use with the command
       object intact *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"bash-result-probe"}]}|}
    in
    check "xp anthropic result bash -> chat tool call"
      (contains reply {|"name":"bash"|}
       && contains reply {|\"command\":\"ls -la\"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","input":"bash-result-probe"}|}
    in
    check "xp anthropic result bash -> responses call"
      (contains reply {|"type":"function_call"|}
       && contains reply {|"name":"bash"|}
       && contains reply {|\"command\":\"ls -la\"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"bash-result-probe"}]}|}
    in
    check "xp chat result bash -> anthropic tool_use"
      (contains reply {|"type":"tool_use"|}
       && contains reply {|"name":"bash"|}
       && contains reply {|"command":"pwd"|}
       && contains reply "hello text");
    (* stream path: input_json_delta fragments assemble
       into the bash command on both wires *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"bash-result-probe"}]}|}
    in
    check "xp anthropic stream bash -> chat fragments"
      (contains reply {|"name":"bash"|}
       && contains reply {|\"command\":\"ls |}
       && contains reply {|-la\"}|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":"bash-result-probe"}]}|}
    in
    check "xp chat stream bash -> anthropic fragments"
      (contains reply {|"type":"tool_use"|}
       && contains reply {|"name":"bash"|}
       && contains reply "input_json_delta"
       && contains reply {|\"command\":\"pw|}
       && contains reply {|d\"}|});

    (* Anthropic bash tool, older version (type
       bash_20241022, name bash): the October 2024
       computer-use beta form of the same client tool --
       schema-less definition, same {command} /
       {restart:true} input as bash_20250124, differing
       only in the computer-use-2024-10-22 beta header it
       needs upstream (inbound anthropic-beta passes
       through) and the retired model it works with. The
       siblings share name and input fields, so the
       synthesised schema names its version in the command
       description -- that is what lets exact-schema
       recognition restore bash_20241022 instead of
       bash_20250124, whose schema stays unmarked. A
       custom tool merely named bash is never rewritten *)
    let bash_old_schema =
      {|{"type":"object","properties":{"command":{"type":"string","description":"The bash command to run (Anthropic bash_20241022); required unless restart is true"},"restart":{"type":"boolean","description":"Set to true to restart the bash session"}}}|}
    in
    let anthropic_bash_old =
      {|{"model":"m1","max_tokens":64,"tools":[{"type":"bash_20241022","name":"bash","cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":"list files"},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_bash0","name":"bash","input":{"command":"ls -la"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_bash0","content":"file-a.txt file-b.txt"}]},{"role":"user","content":"continue"}]}|}
    in
    let reply =
      post_path "a2c1" "/v1/messages" anthropic_bash_old
    in
    check "xp bash 20241022 -> chat function declaration"
      (contains (a2c_capture ()) {|"name": "bash"|}
       && contains (a2c_capture ()) "persistent bash session"
       && contains (a2c_capture ()) "bash_20241022"
       && contains (a2c_capture ()) {|"command"|}
       && contains (a2c_capture ()) {|"restart"|}
       && contains (a2c_capture ()) {|"type": "boolean"|}
       && not
            (contains (a2c_capture ())
               {|"type": "bash_20241022"|})
       && not (contains (a2c_capture ()) "bash_20250124")
       && contains (a2c_capture ()) {|\"command\":\"ls -la\"|}
       && contains (a2c_capture ()) "file-a.txt file-b.txt"
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_bash_old
    in
    check "xp bash 20241022 -> responses declaration"
      (contains (xp_capture ()) {|"name": "bash"|}
       && contains (xp_capture ()) "persistent bash session"
       && contains (xp_capture ()) "bash_20241022"
       && contains (xp_capture ()) {|"restart"|}
       && not
            (contains (xp_capture ())
               {|"type": "bash_20241022"|})
       && contains (xp_capture ()) {|"type": "function_call"|}
       && contains (xp_capture ()) {|\"command\":\"ls -la\"|}
       && contains (xp_capture ()) "file-a.txt file-b.txt"
       && contains reply "resp hello");
    let reply =
      post_path "xpgem1" "/v1/messages" anthropic_bash_old
    in
    check "xp bash 20241022 -> gemini declaration"
      (contains (xp_capture ()) {|"functionDeclarations"|}
       && contains (xp_capture ()) {|"name": "bash"|}
       && contains (xp_capture ()) "persistent bash session"
       && contains (xp_capture ()) "bash_20241022"
       && contains (xp_capture ()) {|"restart"|}
       && not
            (contains (xp_capture ())
               {|"type": "bash_20241022"|})
       && contains (xp_capture ()) {|"functionCall"|}
       && contains (xp_capture ()) {|"command": "ls -la"|}
       && contains (xp_capture ()) {|"functionResponse"|}
       && contains (xp_capture ()) "file-a.txt file-b.txt"
       && contains reply "gem hello");
    (* function form re-entry restores the old version,
       never the 20250124 sibling, history untouched *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"bash","description":"Bash tool","parameters":|}
        ^ bash_old_schema
        ^ {|}}],"messages":[{"role":"user","content":"list files"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_bash0","type":"function","function":{"name":"bash","arguments":"{\"command\":\"ls -la\"}"}}]},{"role":"tool","tool_call_id":"call_bash0","content":"file-a.txt file-b.txt"}]}|})
    in
    check "xp bash 20241022 fn -> anthropic native restore"
      (contains (xp_capture ()) {|"type": "bash_20241022"|}
       && not (contains (xp_capture ()) "bash_20250124")
       && contains (xp_capture ()) {|"name": "bash"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) {|"type": "tool_use"|}
       && contains (xp_capture ()) {|"command": "ls -la"|}
       && contains (xp_capture ()) "file-a.txt file-b.txt"
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","tools":[{"type":"function","name":"bash","description":"Bash tool","parameters":|}
        ^ bash_old_schema
        ^ {|}],"input":[{"type":"message","role":"user","content":"list files"},{"type":"function_call","call_id":"call_bash0","name":"bash","arguments":"{\"restart\":true}"},{"type":"function_call_output","call_id":"call_bash0","output":"bash session restarted"}]}|})
    in
    check "xp bash 20241022 responses fn -> anthropic native"
      (contains (xp_capture ()) {|"type": "bash_20241022"|}
       && not (contains (xp_capture ()) "bash_20250124")
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) {|"restart": true|}
       && contains (xp_capture ()) "bash session restarted"
       && contains reply "ant hello");
    (* tolerated Anthropic definition on a Chat request
       restores verbatim, cache_control included *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"bash_20241022","name":"bash","cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":"list files"}]}|}
    in
    check "xp bash 20241022 definition verbatim -> anthropic"
      (contains (xp_capture ()) {|"type": "bash_20241022"|}
       && not (contains (xp_capture ()) "bash_20250124")
       && contains (xp_capture ()) {|"cache_control"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* a custom tool merely named bash keeps its own
       description/schema on every wire, old version or
       not *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"bash","description":"custom shell","parameters":{"type":"object","properties":{"script":{"type":"string"}}}}}],"messages":[{"role":"user","content":"run it"}]}|}
    in
    check "xp custom bash tool -> anthropic not 20241022"
      (not (contains (xp_capture ()) "bash_20241022")
       && contains (xp_capture ()) "custom shell"
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* near-miss schema (version marker but no restart)
       is not the synthesised declaration and stays
       custom *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"bash","description":"run a command","parameters":{"type":"object","properties":{"command":{"type":"string","description":"The bash command to run (Anthropic bash_20241022); required unless restart is true"}}}}}],"messages":[{"role":"user","content":"run it"}]}|}
    in
    check "xp near-miss bash 20241022 schema -> custom"
      (not
         (contains (xp_capture ()) {|"type": "bash_20241022"|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* versioned type under a wrong name is not the bash
       tool and gets no synthesised declaration *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"bash_20241022","name":"shell"}],"messages":[{"role":"user","content":"run it"}]}|}
    in
    check "xp bash 20241022 wrong name -> not synthesised"
      (contains (a2c_capture ()) {|"name": "shell"|}
       && not (contains (a2c_capture ()) {|"restart"|})
       && not (contains (a2c_capture ()) "persistent bash")
       && contains reply "hello text");
    (* restart call and error tool_result stay visible *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"bash_20241022","name":"bash"}],"messages":[{"role":"assistant","content":[{"type":"tool_use","id":"toolu_bash0","name":"bash","input":{"restart":true}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_bash0","content":"bash session restarted"}]},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_bash1","name":"bash","input":{"command":"frobnicate"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_bash1","is_error":true,"content":"bash: frobnicate: command not found"}]}]}|}
    in
    check "xp bash 20241022 restart+error -> chat visible"
      (contains (a2c_capture ()) {|\"restart\":true|}
       && contains (a2c_capture ()) "bash session restarted"
       && contains (a2c_capture ())
            "bash: frobnicate: command not found"
       && contains reply "hello text");
    (* same-protocol Anthropic passthrough is verbatim *)
    let reply = post_messages "ant1" anthropic_bash_old in
    check "xp bash 20241022 anthropic passthrough verbatim"
      (reply = anthropic_bash_old);

    (* Anthropic advisor tool (type advisor_20260301,
       name advisor): a server tool, beta header
       advisor-tool-2026-03-01 upstream (inbound
       anthropic-beta passes through). Required model,
       optional max_uses / max_tokens / caching
       {type:ephemeral, ttl:5m|1h}, plus the generic
       cache_control / allowed_callers / defer_loading /
       strict; no description or input_schema, the call
       input is always empty (the server supplies the
       transcript) and the answer returns as
       advisor_tool_result (covered above). Flattening
       the definition to a bare function named advisor
       with empty parameters drops the advisor model and
       its caps, so it rides the canonical form:
       verbatim definition kept, Chat/Responses/Gemini
       get a function declaration whose schema properties
       carry the definition configuration exactly (model
       and caching as single-value enums, the integer
       caps as minimum=maximum), and a function
       declaration matching that shape exactly is
       recognised on re-entry and restored natively. A
       custom tool merely named advisor, a near-miss
       schema, and a synthesised schema without the
       required model are never rewritten *)
    let advisor_schema =
      {|{"type":"object","properties":{"model":{"type":"string","description":"Fixed advisor model (Anthropic advisor_20260301); definition configuration, not call input","enum":["claude-opus-4-8"]},"max_uses":{"type":"integer","description":"Maximum advisor calls in a single turn (Anthropic advisor_20260301); definition configuration, not call input","minimum":3,"maximum":3},"max_tokens":{"type":"integer","description":"Maximum advisor output tokens per call, thinking plus text (Anthropic advisor_20260301); definition configuration, not call input","minimum":2048,"maximum":2048},"caching":{"type":"object","description":"Advisor prompt caching (Anthropic advisor_20260301); definition configuration, not call input","properties":{"type":{"type":"string","description":"Caching type (Anthropic advisor_20260301)","enum":["ephemeral"]},"ttl":{"type":"string","description":"Caching TTL (Anthropic advisor_20260301)","enum":["1h"]}}}}}|}
    in
    let anthropic_advisor =
      {|{"model":"m1","max_tokens":64,"tools":[{"type":"advisor_20260301","name":"advisor","model":"claude-opus-4-8","max_uses":3,"max_tokens":2048,"caching":{"type":"ephemeral","ttl":"1h"},"cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":"plan it"},{"role":"assistant","content":[{"type":"server_tool_use","id":"srvtoolu_16","name":"advisor","input":{}},{"type":"advisor_tool_result","tool_use_id":"srvtoolu_16","content":{"type":"advisor_result","text":"advise: split the work","stop_reason":"end_turn"}}]},{"role":"user","content":"continue"}]}|}
    in
    let reply =
      post_path "a2c1" "/v1/messages" anthropic_advisor
    in
    check "xp advisor tool -> chat function declaration"
      (contains (a2c_capture ()) {|"name": "advisor"|}
       && contains (a2c_capture ())
            "consult the advisor model claude-opus-4-8"
       && contains (a2c_capture ()) "Call with no arguments"
       && contains (a2c_capture ())
            "advisor-tool-2026-03-01"
       && contains (a2c_capture ()) {|"max_uses"|}
       && contains (a2c_capture ()) {|"minimum": 3|}
       && contains (a2c_capture ()) {|"maximum": 2048|}
       && contains (a2c_capture ()) {|"caching"|}
       && contains (a2c_capture ()) {|"1h"|}
       && not
            (contains (a2c_capture ())
               {|"type": "advisor_20260301"|})
       && contains (a2c_capture ()) "advise: split the work"
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_advisor
    in
    check "xp advisor tool -> responses declaration"
      (contains (xp_capture ()) {|"name": "advisor"|}
       && contains (xp_capture ())
            "consult the advisor model claude-opus-4-8"
       && contains (xp_capture ()) "Call with no arguments"
       && contains (xp_capture ()) {|"max_uses"|}
       && contains (xp_capture ()) {|"caching"|}
       && not
            (contains (xp_capture ())
               {|"type": "advisor_20260301"|})
       && contains (xp_capture ()) "advise: split the work"
       && contains reply "resp hello");
    let reply =
      post_path "xpgem1" "/v1/messages" anthropic_advisor
    in
    check "xp advisor tool -> gemini declaration"
      (contains (xp_capture ()) {|"functionDeclarations"|}
       && contains (xp_capture ()) {|"name": "advisor"|}
       && contains (xp_capture ())
            "consult the advisor model claude-opus-4-8"
       && contains (xp_capture ()) "Call with no arguments"
       && contains (xp_capture ()) {|"max_uses"|}
       && contains (xp_capture ()) {|"caching"|}
       && not
            (contains (xp_capture ())
               {|"type": "advisor_20260301"|})
       && contains (xp_capture ()) "advise: split the work"
       && contains reply "gem hello");
    (* function form re-entry restores the native
       definition with every configuration field *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"advisor","description":"Advisor tool","parameters":|}
        ^ advisor_schema
        ^ {|}}],"messages":[{"role":"user","content":"plan it"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_adv0","type":"function","function":{"name":"advisor","arguments":"{}"}}]},{"role":"tool","tool_call_id":"call_adv0","content":"advise: split the work"}]}|})
    in
    check "xp advisor fn -> anthropic native restore"
      (contains (xp_capture ()) {|"type": "advisor_20260301"|}
       && contains (xp_capture ()) {|"name": "advisor"|}
       && contains (xp_capture ())
            {|"model": "claude-opus-4-8"|}
       && contains (xp_capture ()) {|"max_uses": 3|}
       && contains (xp_capture ()) {|"max_tokens": 2048|}
       && contains (xp_capture ()) {|"caching"|}
       && contains (xp_capture ()) {|"ttl": "1h"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) "advise: split the work"
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","tools":[{"type":"function","name":"advisor","description":"Advisor tool","parameters":|}
        ^ advisor_schema
        ^ {|}],"input":[{"type":"message","role":"user","content":"plan it"},{"type":"function_call","call_id":"call_adv0","name":"advisor","arguments":"{}"},{"type":"function_call_output","call_id":"call_adv0","output":"advise: split the work"}]}|})
    in
    check "xp advisor responses fn -> anthropic native"
      (contains (xp_capture ()) {|"type": "advisor_20260301"|}
       && contains (xp_capture ())
            {|"model": "claude-opus-4-8"|}
       && contains (xp_capture ()) {|"max_uses": 3|}
       && contains (xp_capture ()) {|"ttl": "1h"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) "advise: split the work"
       && contains reply "ant hello");
    (* tolerated Anthropic definition on a Chat request
       restores verbatim, generic fields included *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"advisor_20260301","name":"advisor","model":"claude-opus-4-8","max_uses":3,"cache_control":{"type":"ephemeral"},"defer_loading":true}],"messages":[{"role":"user","content":"plan it"}]}|}
    in
    check "xp advisor definition verbatim -> anthropic"
      (contains (xp_capture ()) {|"type": "advisor_20260301"|}
       && contains (xp_capture ())
            {|"model": "claude-opus-4-8"|}
       && contains (xp_capture ()) {|"max_uses": 3|}
       && contains (xp_capture ()) {|"cache_control"|}
       && contains (xp_capture ()) {|"defer_loading": true|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* model-only schema restores the minimal definition,
       no invented caps *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"advisor","description":"Advisor tool","parameters":{"type":"object","properties":{"model":{"type":"string","description":"Fixed advisor model (Anthropic advisor_20260301); definition configuration, not call input","enum":["claude-opus-4-8"]}}}}}],"messages":[{"role":"user","content":"plan it"}]}|}
    in
    check "xp advisor model-only fn -> anthropic minimal"
      (contains (xp_capture ()) {|"type": "advisor_20260301"|}
       && contains (xp_capture ())
            {|"model": "claude-opus-4-8"|}
       && not (contains (xp_capture ()) {|"max_uses"|})
       && not (contains (xp_capture ()) {|"caching"|})
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* a custom tool merely named advisor keeps its own
       description/schema on every wire *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"advisor","description":"custom counsel","parameters":{"type":"object","properties":{"question":{"type":"string"}}}}}],"messages":[{"role":"user","content":"advise me"}]}|}
    in
    check "xp custom advisor tool -> anthropic stays custom"
      (not (contains (xp_capture ()) "advisor_20260301")
       && contains (xp_capture ()) "custom counsel"
       && contains (xp_capture ()) {|"input_schema"|}
       && contains (xp_capture ()) {|"question"|}
       && contains reply "ant hello");
    (* near-miss schema (exact configuration plus a call
       input property) is not the synthesised declaration
       and stays custom *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"advisor","description":"Advisor tool","parameters":{"type":"object","properties":{"model":{"type":"string","description":"Fixed advisor model (Anthropic advisor_20260301); definition configuration, not call input","enum":["claude-opus-4-8"]},"question":{"type":"string"}}}}}],"messages":[{"role":"user","content":"advise me"}]}|}
    in
    check "xp near-miss advisor schema -> custom"
      (not
         (contains (xp_capture ())
            {|"type": "advisor_20260301"|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* versioned type under a wrong name is not the
       advisor tool and gets no synthesised declaration *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"advisor_20260301","name":"counsel","model":"claude-opus-4-8"}],"messages":[{"role":"user","content":"plan it"}]}|}
    in
    check "xp advisor wrong name -> not synthesised"
      (contains (a2c_capture ()) {|"name": "counsel"|}
       && not
            (contains (a2c_capture ())
               "Call with no arguments")
       && not
            (contains (a2c_capture ()) "consult the advisor")
       && contains reply "hello text");
    (* a definition without the required model still
       synthesises (its caps ride the schema) but the
       resulting declaration cannot restore a valid
       native definition and stays custom on re-entry *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"advisor_20260301","name":"advisor","max_uses":2}],"messages":[{"role":"user","content":"plan it"}]}|}
    in
    check "xp advisor missing model -> chat synthesised"
      (contains (a2c_capture ()) {|"name": "advisor"|}
       && contains (a2c_capture ()) "Call with no arguments"
       && contains (a2c_capture ()) {|"max_uses"|}
       && contains (a2c_capture ()) {|"minimum": 2|}
       && not (contains (a2c_capture ()) "claude-opus-4-8")
       && contains reply "hello text");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"advisor","description":"Advisor tool","parameters":{"type":"object","properties":{"max_uses":{"type":"integer","description":"Maximum advisor calls in a single turn (Anthropic advisor_20260301); definition configuration, not call input","minimum":2,"maximum":2}}}}}],"messages":[{"role":"user","content":"plan it"}]}|}
    in
    check "xp advisor no-model schema -> stays custom"
      (not
         (contains (xp_capture ())
            {|"type": "advisor_20260301"|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* same-protocol Anthropic passthrough is verbatim *)
    let reply = post_messages "ant1" anthropic_advisor in
    check "xp advisor anthropic passthrough verbatim"
      (reply = anthropic_advisor);

    (* Anthropic web search tool (types
       web_search_20250305 / web_search_20260209 /
       web_search_20260318, name web_search): a server
       tool, no beta header. Optional max_uses,
       allowed_domains / blocked_domains (not both),
       user_location {type:approximate, city, region,
       country, timezone} and allowed_callers on every
       version (20260209+ defaults it to the code
       execution caller for dynamic filtering),
       response_inclusion on 20260318, plus the generic
       cache_control / defer_loading / strict; no
       description or input_schema, the call is a
       server_tool_use named web_search with input
       {query} and the answer returns as
       web_search_tool_result (covered above). Flattening
       the definition to a bare function named web_search
       drops the version and every configuration field,
       so it rides the canonical form: verbatim
       definition kept, Chat/Responses/Gemini get a
       function declaration whose required query property
       is the real call input (its description carries
       the exact version) and whose remaining properties
       carry the definition configuration exactly
       (max_uses as minimum=maximum, the domain/caller
       arrays and the user_location object as
       single-value enums, response_inclusion as a
       single-value enum), and a function declaration
       matching that shape exactly is recognised on
       re-entry and restored natively. A custom tool
       merely named web_search and near-miss schemas are
       never rewritten *)
    let web_search_schema =
      {|{"type":"object","properties":{"query":{"type":"string","description":"Search query (Anthropic web_search_20260318)"},"max_uses":{"type":"integer","description":"Maximum web searches in a single turn (Anthropic web_search); definition configuration, not call input","minimum":5,"maximum":5},"allowed_domains":{"type":"array","description":"Only include results from these domains (Anthropic web_search); definition configuration, not call input","items":{"type":"string"},"enum":[["example.com","trusteddomain.org/blog"]]},"user_location":{"type":"object","description":"Approximate user location for localised results (Anthropic web_search); definition configuration, not call input","enum":[{"type":"approximate","city":"San Francisco","region":"California","country":"US","timezone":"America/Los_Angeles"}]},"allowed_callers":{"type":"array","description":"Callers allowed to invoke web search (Anthropic web_search); definition configuration, not call input","items":{"type":"string"},"enum":[["direct"]]},"response_inclusion":{"type":"string","description":"Response inclusion for consumed search results (Anthropic web_search); definition configuration, not call input","enum":["excluded"]}},"required":["query"]}|}
    in
    let anthropic_web_search =
      {|{"model":"m1","max_tokens":64,"tools":[{"type":"web_search_20260318","name":"web_search","max_uses":5,"allowed_domains":["example.com","trusteddomain.org/blog"],"user_location":{"type":"approximate","city":"San Francisco","region":"California","country":"US","timezone":"America/Los_Angeles"},"allowed_callers":["direct"],"response_inclusion":"excluded","cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":"search it"},{"role":"assistant","content":[{"type":"server_tool_use","id":"srvtoolu_ws","name":"web_search","input":{"query":"ocaml docs"}},{"type":"web_search_tool_result","tool_use_id":"srvtoolu_ws","content":[{"type":"web_search_result","url":"https://example.com/a","title":"Example A","encrypted_content":"enc1","page_age":"2026-01-01"}]}]},{"role":"user","content":"continue"}]}|}
    in
    let reply =
      post_path "a2c1" "/v1/messages" anthropic_web_search
    in
    check "xp web search tool -> chat function declaration"
      (contains (a2c_capture ()) {|"name": "web_search"|}
       && contains (a2c_capture ()) "Search the web"
       && contains (a2c_capture ())
            "Call with a query string only"
       && contains (a2c_capture ())
            "Search query (Anthropic web_search_20260318)"
       && contains (a2c_capture ()) {|"required": [|}
       && contains (a2c_capture ()) {|"max_uses"|}
       && contains (a2c_capture ()) {|"minimum": 5|}
       && contains (a2c_capture ()) {|"allowed_domains"|}
       && contains (a2c_capture ()) "trusteddomain.org/blog"
       && contains (a2c_capture ()) {|"user_location"|}
       && contains (a2c_capture ()) "America/Los_Angeles"
       && contains (a2c_capture ()) {|"allowed_callers"|}
       && contains (a2c_capture ()) {|"response_inclusion"|}
       && contains (a2c_capture ()) {|"excluded"|}
       && not
            (contains (a2c_capture ())
               {|"type": "web_search_20260318"|})
       && contains (a2c_capture ()) "ocaml docs"
       && contains (a2c_capture ()) "Example A"
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages"
        anthropic_web_search
    in
    check "xp web search tool -> responses declaration"
      (contains (xp_capture ()) {|"name": "web_search"|}
       && contains (xp_capture ()) "Search the web"
       && contains (xp_capture ())
            "Call with a query string only"
       && contains (xp_capture ()) {|"max_uses"|}
       && contains (xp_capture ()) {|"allowed_domains"|}
       && contains (xp_capture ()) {|"user_location"|}
       && contains (xp_capture ()) {|"response_inclusion"|}
       && not
            (contains (xp_capture ())
               {|"type": "web_search_20260318"|})
       && contains (xp_capture ()) "ocaml docs"
       && contains (xp_capture ()) "Example A"
       && contains reply "resp hello");
    let reply =
      post_path "xpgem1" "/v1/messages" anthropic_web_search
    in
    check "xp web search tool -> gemini declaration"
      (contains (xp_capture ()) {|"functionDeclarations"|}
       && contains (xp_capture ()) {|"name": "web_search"|}
       && contains (xp_capture ()) "Search the web"
       && contains (xp_capture ())
            "Call with a query string only"
       && contains (xp_capture ()) {|"max_uses"|}
       && contains (xp_capture ()) {|"allowed_domains"|}
       && contains (xp_capture ()) {|"user_location"|}
       && contains (xp_capture ()) {|"response_inclusion"|}
       && not
            (contains (xp_capture ())
               {|"type": "web_search_20260318"|})
       && contains (xp_capture ()) "ocaml docs"
       && contains (xp_capture ()) "Example A"
       && contains reply "gem hello");
    (* streaming request carries the same declaration *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"tools":[{"type":"web_search_20250305","name":"web_search","max_uses":2}],"messages":[{"role":"user","content":"search it"}]}|}
    in
    check "xp web search tool -> chat stream declaration"
      (contains (a2c_capture ()) {|"name": "web_search"|}
       && contains (a2c_capture ())
            "Search query (Anthropic web_search_20250305)"
       && contains (a2c_capture ()) {|"minimum": 2|}
       && contains reply "event: message_start");
    (* function form re-entry restores the native
       definition with version and every configuration
       field; the call itself carries only the query *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"web_search","description":"Web search tool","parameters":|}
        ^ web_search_schema
        ^ {|}}],"messages":[{"role":"user","content":"search it"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_ws0","type":"function","function":{"name":"web_search","arguments":"{\"query\":\"ocaml docs\"}"}}]},{"role":"tool","tool_call_id":"call_ws0","content":"Example A https://example.com/a"}]}|})
    in
    check "xp web search fn -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "web_search_20260318"|}
       && contains (xp_capture ()) {|"name": "web_search"|}
       && contains (xp_capture ()) {|"max_uses": 5|}
       && contains (xp_capture ()) {|"allowed_domains": [|}
       && contains (xp_capture ()) "trusteddomain.org/blog"
       && contains (xp_capture ()) {|"user_location": {|}
       && contains (xp_capture ()) {|"city": "San Francisco"|}
       && contains (xp_capture ())
            {|"timezone": "America/Los_Angeles"|}
       && contains (xp_capture ()) {|"allowed_callers": [|}
       && contains (xp_capture ())
            {|"response_inclusion": "excluded"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) {|"query": "ocaml docs"|}
       && contains (xp_capture ()) "Example A"
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","tools":[{"type":"function","name":"web_search","description":"Web search tool","parameters":|}
        ^ web_search_schema
        ^ {|}],"input":[{"type":"message","role":"user","content":"search it"},{"type":"function_call","call_id":"call_ws0","name":"web_search","arguments":"{\"query\":\"ocaml docs\"}"},{"type":"function_call_output","call_id":"call_ws0","output":"Example A https://example.com/a"}]}|})
    in
    check "xp web search responses fn -> anthropic native"
      (contains (xp_capture ())
         {|"type": "web_search_20260318"|}
       && contains (xp_capture ()) {|"max_uses": 5|}
       && contains (xp_capture ()) "trusteddomain.org/blog"
       && contains (xp_capture ())
            {|"response_inclusion": "excluded"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) {|"query": "ocaml docs"|}
       && contains (xp_capture ()) "Example A"
       && contains reply "ant hello");
    (* tolerated Anthropic definition on a Chat request
       restores verbatim, generic fields included *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"web_search_20250305","name":"web_search","blocked_domains":["untrustedsource.com"],"cache_control":{"type":"ephemeral"},"defer_loading":true,"strict":true}],"messages":[{"role":"user","content":"search it"}]}|}
    in
    check "xp web search definition verbatim -> anthropic"
      (contains (xp_capture ())
         {|"type": "web_search_20250305"|}
       && contains (xp_capture ()) {|"blocked_domains": [|}
       && contains (xp_capture ()) "untrustedsource.com"
       && contains (xp_capture ()) {|"cache_control"|}
       && contains (xp_capture ()) {|"defer_loading": true|}
       && contains (xp_capture ()) {|"strict": true|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* query-only schema restores the minimal definition
       at the version the query description carries, no
       invented configuration *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"web_search","description":"Web search tool","parameters":{"type":"object","properties":{"query":{"type":"string","description":"Search query (Anthropic web_search_20260209)"}},"required":["query"]}}}],"messages":[{"role":"user","content":"search it"}]}|}
    in
    check "xp web search query-only fn -> anthropic minimal"
      (contains (xp_capture ())
         {|"type": "web_search_20260209"|}
       && not (contains (xp_capture ()) {|"max_uses"|})
       && not (contains (xp_capture ()) {|"allowed_domains"|})
       && not (contains (xp_capture ()) {|"user_location"|})
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* a custom tool merely named web_search keeps its
       own description/schema on every wire *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"web_search","description":"custom search","parameters":{"type":"object","properties":{"query":{"type":"string"}},"required":["query"]}}}],"messages":[{"role":"user","content":"search it"}]}|}
    in
    check "xp custom web_search tool -> anthropic custom"
      (not (contains (xp_capture ()) "web_search_202")
       && contains (xp_capture ()) "custom search"
       && contains (xp_capture ()) {|"input_schema"|}
       && contains (xp_capture ()) {|"query"|}
       && contains reply "ant hello");
    (* near-miss schema (exact query marker plus an extra
       call-input property) is not the synthesised
       declaration and stays custom *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"web_search","description":"Web search tool","parameters":{"type":"object","properties":{"query":{"type":"string","description":"Search query (Anthropic web_search_20250305)"},"limit":{"type":"integer"}},"required":["query"]}}}],"messages":[{"role":"user","content":"search it"}]}|}
    in
    check "xp near-miss web search schema -> custom"
      (not
         (contains (xp_capture ())
            {|"type": "web_search_20250305"|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* synthesised shape without the required query is
       not recognised either *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"web_search","description":"Web search tool","parameters":{"type":"object","properties":{"query":{"type":"string","description":"Search query (Anthropic web_search_20250305)"}}}}}],"messages":[{"role":"user","content":"search it"}]}|}
    in
    check "xp web search schema w/o required -> custom"
      (not
         (contains (xp_capture ())
            {|"type": "web_search_20250305"|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* unknown version marker is not recognised *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"web_search","description":"Web search tool","parameters":{"type":"object","properties":{"query":{"type":"string","description":"Search query (Anthropic web_search_20250101)"}},"required":["query"]}}}],"messages":[{"role":"user","content":"search it"}]}|}
    in
    check "xp web search unknown version -> custom"
      (not
         (contains (xp_capture ())
            {|"type": "web_search_20250101"|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* versioned type under a wrong name is not the web
       search tool and gets no synthesised declaration *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"web_search_20250305","name":"search_web","max_uses":2}],"messages":[{"role":"user","content":"search it"}]}|}
    in
    check "xp web search wrong name -> not synthesised"
      (contains (a2c_capture ()) {|"name": "search_web"|}
       && not
            (contains (a2c_capture ())
               "Call with a query string only")
       && not (contains (a2c_capture ()) "Search the web")
       && contains reply "hello text");
    (* same-protocol Anthropic passthrough is verbatim *)
    let reply = post_messages "ant1" anthropic_web_search in
    check "xp web search anthropic passthrough verbatim"
      (reply = anthropic_web_search);

    (* Anthropic web fetch tool (types
       web_fetch_20250910 basic, web_fetch_20260209
       dynamic filtering, web_fetch_20260309 cache
       bypass, web_fetch_20260318 response inclusion,
       name web_fetch): a server tool, no beta header
       (the historical web-fetch-2025-09-10 beta is
       gone). Optional max_uses, allowed_domains /
       blocked_domains (not both), url_sources
       {client_tool_results:{type:none}}, citations
       {enabled}, max_content_tokens and allowed_callers
       on every version, use_cache on 20260309+,
       response_inclusion on 20260318, plus the generic
       cache_control / defer_loading / strict; no
       description or input_schema, the call is a
       server_tool_use named web_fetch with input {url}
       and the answer returns as web_fetch_tool_result
       (covered above). Flattening the definition to a
       bare function named web_fetch drops the version
       and every configuration field, so it rides the
       canonical form: verbatim definition kept,
       Chat/Responses/Gemini get a function declaration
       whose required url property is the real call
       input (its description carries the exact version)
       and whose remaining properties carry the
       definition configuration exactly (max_uses and
       max_content_tokens as minimum=maximum, the
       domain/caller arrays and the url_sources /
       citations objects as single-value enums,
       use_cache as a single-value boolean enum,
       response_inclusion as a single-value enum), and
       a function declaration matching that shape
       exactly is recognised on re-entry and restored
       natively. A custom tool merely named web_fetch
       and near-miss schemas are never rewritten *)
    let web_fetch_schema =
      {|{"type":"object","properties":{"url":{"type":"string","description":"URL to fetch (Anthropic web_fetch_20260318)"},"max_uses":{"type":"integer","description":"Maximum web fetches in a single turn (Anthropic web_fetch); definition configuration, not call input","minimum":5,"maximum":5},"allowed_domains":{"type":"array","description":"Only fetch from these domains (Anthropic web_fetch); definition configuration, not call input","items":{"type":"string"},"enum":[["example.com","docs.example.com/blog"]]},"url_sources":{"type":"object","description":"Sources contributing fetchable URLs (Anthropic web_fetch); definition configuration, not call input","enum":[{"client_tool_results":{"type":"none"}}]},"citations":{"type":"object","description":"Citations for fetched content (Anthropic web_fetch); definition configuration, not call input","enum":[{"enabled":true}]},"max_content_tokens":{"type":"integer","description":"Maximum fetched content length in tokens (Anthropic web_fetch); definition configuration, not call input","minimum":100000,"maximum":100000},"allowed_callers":{"type":"array","description":"Callers allowed to invoke web fetch (Anthropic web_fetch); definition configuration, not call input","items":{"type":"string"},"enum":[["direct"]]},"use_cache":{"type":"boolean","description":"Whether cached fetched content may be returned (Anthropic web_fetch); definition configuration, not call input","enum":[false]},"response_inclusion":{"type":"string","description":"Response inclusion for consumed fetch results (Anthropic web_fetch); definition configuration, not call input","enum":["excluded"]}},"required":["url"]}|}
    in
    let anthropic_web_fetch =
      {|{"model":"m1","max_tokens":64,"tools":[{"type":"web_fetch_20260318","name":"web_fetch","max_uses":5,"allowed_domains":["example.com","docs.example.com/blog"],"url_sources":{"client_tool_results":{"type":"none"}},"citations":{"enabled":true},"max_content_tokens":100000,"allowed_callers":["direct"],"use_cache":false,"response_inclusion":"excluded","cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":"fetch https://example.com/article"},{"role":"assistant","content":[{"type":"server_tool_use","id":"srvtoolu_wf","name":"web_fetch","input":{"url":"https://example.com/article"}},{"type":"web_fetch_tool_result","tool_use_id":"srvtoolu_wf","content":{"type":"web_fetch_result","url":"https://example.com/article","retrieved_at":"2026-12-02T03:04:05Z","content":{"type":"document","title":"Article Title","citations":{"enabled":true},"source":{"type":"text","media_type":"text/plain","data":"fetched article body"}}}}]},{"role":"user","content":"continue"}]}|}
    in
    let reply =
      post_path "a2c1" "/v1/messages" anthropic_web_fetch
    in
    check "xp web fetch tool -> chat function declaration"
      (contains (a2c_capture ()) {|"name": "web_fetch"|}
       && contains (a2c_capture ()) "Fetch the full content"
       && contains (a2c_capture ())
            "Call with a URL string only"
       && contains (a2c_capture ())
            "URL to fetch (Anthropic web_fetch_20260318)"
       && contains (a2c_capture ()) {|"required": [|}
       && contains (a2c_capture ()) {|"max_uses"|}
       && contains (a2c_capture ()) {|"minimum": 5|}
       && contains (a2c_capture ()) {|"allowed_domains"|}
       && contains (a2c_capture ()) "docs.example.com/blog"
       && contains (a2c_capture ()) {|"url_sources"|}
       && contains (a2c_capture ()) {|"client_tool_results"|}
       && contains (a2c_capture ()) {|"citations"|}
       && contains (a2c_capture ()) {|"max_content_tokens"|}
       && contains (a2c_capture ()) {|"minimum": 100000|}
       && contains (a2c_capture ()) {|"allowed_callers"|}
       && contains (a2c_capture ()) {|"use_cache"|}
       && contains (a2c_capture ()) {|"response_inclusion"|}
       && contains (a2c_capture ()) {|"excluded"|}
       && not
            (contains (a2c_capture ())
               {|"type": "web_fetch_20260318"|})
       && contains (a2c_capture ())
            "https://example.com/article"
       && contains (a2c_capture ()) "fetched article body"
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages"
        anthropic_web_fetch
    in
    check "xp web fetch tool -> responses declaration"
      (contains (xp_capture ()) {|"name": "web_fetch"|}
       && contains (xp_capture ()) "Fetch the full content"
       && contains (xp_capture ())
            "Call with a URL string only"
       && contains (xp_capture ()) {|"max_uses"|}
       && contains (xp_capture ()) {|"allowed_domains"|}
       && contains (xp_capture ()) {|"url_sources"|}
       && contains (xp_capture ()) {|"citations"|}
       && contains (xp_capture ()) {|"max_content_tokens"|}
       && contains (xp_capture ()) {|"use_cache"|}
       && contains (xp_capture ()) {|"response_inclusion"|}
       && not
            (contains (xp_capture ())
               {|"type": "web_fetch_20260318"|})
       && contains (xp_capture ())
            "https://example.com/article"
       && contains (xp_capture ()) "fetched article body"
       && contains reply "resp hello");
    let reply =
      post_path "xpgem1" "/v1/messages" anthropic_web_fetch
    in
    check "xp web fetch tool -> gemini declaration"
      (contains (xp_capture ()) {|"functionDeclarations"|}
       && contains (xp_capture ()) {|"name": "web_fetch"|}
       && contains (xp_capture ()) "Fetch the full content"
       && contains (xp_capture ())
            "Call with a URL string only"
       && contains (xp_capture ()) {|"max_uses"|}
       && contains (xp_capture ()) {|"allowed_domains"|}
       && contains (xp_capture ()) {|"url_sources"|}
       && contains (xp_capture ()) {|"citations"|}
       && contains (xp_capture ()) {|"max_content_tokens"|}
       && contains (xp_capture ()) {|"use_cache"|}
       && contains (xp_capture ()) {|"response_inclusion"|}
       && not
            (contains (xp_capture ())
               {|"type": "web_fetch_20260318"|})
       && contains (xp_capture ())
            "https://example.com/article"
       && contains (xp_capture ()) "fetched article body"
       && contains reply "gem hello");
    (* streaming request carries the same declaration *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"tools":[{"type":"web_fetch_20250910","name":"web_fetch","max_uses":2}],"messages":[{"role":"user","content":"fetch it"}]}|}
    in
    check "xp web fetch tool -> chat stream declaration"
      (contains (a2c_capture ()) {|"name": "web_fetch"|}
       && contains (a2c_capture ())
            "URL to fetch (Anthropic web_fetch_20250910)"
       && contains (a2c_capture ()) {|"minimum": 2|}
       && contains reply "event: message_start");
    (* function form re-entry restores the native
       definition with version and every configuration
       field; the call itself carries only the url *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"web_fetch","description":"Web fetch tool","parameters":|}
        ^ web_fetch_schema
        ^ {|}}],"messages":[{"role":"user","content":"fetch it"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_wf0","type":"function","function":{"name":"web_fetch","arguments":"{\"url\":\"https://example.com/article\"}"}}]},{"role":"tool","tool_call_id":"call_wf0","content":"Article Title https://example.com/article"}]}|})
    in
    check "xp web fetch fn -> anthropic native restore"
      (contains (xp_capture ())
         {|"type": "web_fetch_20260318"|}
       && contains (xp_capture ()) {|"name": "web_fetch"|}
       && contains (xp_capture ()) {|"max_uses": 5|}
       && contains (xp_capture ()) {|"allowed_domains": [|}
       && contains (xp_capture ()) "docs.example.com/blog"
       && contains (xp_capture ()) {|"url_sources": {|}
       && contains (xp_capture ()) {|"client_tool_results"|}
       && contains (xp_capture ()) {|"citations": {|}
       && contains (xp_capture ())
            {|"max_content_tokens": 100000|}
       && contains (xp_capture ()) {|"allowed_callers": [|}
       && contains (xp_capture ()) {|"use_cache": false|}
       && contains (xp_capture ())
            {|"response_inclusion": "excluded"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ())
            {|"url": "https://example.com/article"|}
       && contains (xp_capture ()) "Article Title"
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","tools":[{"type":"function","name":"web_fetch","description":"Web fetch tool","parameters":|}
        ^ web_fetch_schema
        ^ {|}],"input":[{"type":"message","role":"user","content":"fetch it"},{"type":"function_call","call_id":"call_wf0","name":"web_fetch","arguments":"{\"url\":\"https://example.com/article\"}"},{"type":"function_call_output","call_id":"call_wf0","output":"Article Title https://example.com/article"}]}|})
    in
    check "xp web fetch responses fn -> anthropic native"
      (contains (xp_capture ())
         {|"type": "web_fetch_20260318"|}
       && contains (xp_capture ()) {|"max_uses": 5|}
       && contains (xp_capture ()) "docs.example.com/blog"
       && contains (xp_capture ()) {|"use_cache": false|}
       && contains (xp_capture ())
            {|"response_inclusion": "excluded"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ())
            {|"url": "https://example.com/article"|}
       && contains (xp_capture ()) "Article Title"
       && contains reply "ant hello");
    (* tolerated Anthropic definition on a Chat request
       restores verbatim, generic fields included *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"web_fetch_20260309","name":"web_fetch","blocked_domains":["private.example.com"],"use_cache":false,"cache_control":{"type":"ephemeral"},"defer_loading":true,"strict":true}],"messages":[{"role":"user","content":"fetch it"}]}|}
    in
    check "xp web fetch definition verbatim -> anthropic"
      (contains (xp_capture ())
         {|"type": "web_fetch_20260309"|}
       && contains (xp_capture ()) {|"blocked_domains": [|}
       && contains (xp_capture ()) "private.example.com"
       && contains (xp_capture ()) {|"use_cache": false|}
       && contains (xp_capture ()) {|"cache_control"|}
       && contains (xp_capture ()) {|"defer_loading": true|}
       && contains (xp_capture ()) {|"strict": true|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* url-only schema restores the minimal definition
       at the version the url description carries, no
       invented configuration *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"web_fetch","description":"Web fetch tool","parameters":{"type":"object","properties":{"url":{"type":"string","description":"URL to fetch (Anthropic web_fetch_20260209)"}},"required":["url"]}}}],"messages":[{"role":"user","content":"fetch it"}]}|}
    in
    check "xp web fetch url-only fn -> anthropic minimal"
      (contains (xp_capture ())
         {|"type": "web_fetch_20260209"|}
       && not (contains (xp_capture ()) {|"max_uses"|})
       && not (contains (xp_capture ()) {|"allowed_domains"|})
       && not (contains (xp_capture ()) {|"url_sources"|})
       && not (contains (xp_capture ()) {|"use_cache"|})
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* a custom tool merely named web_fetch keeps its
       own description/schema on every wire *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"web_fetch","description":"custom fetch","parameters":{"type":"object","properties":{"url":{"type":"string"}},"required":["url"]}}}],"messages":[{"role":"user","content":"fetch it"}]}|}
    in
    check "xp custom web_fetch tool -> anthropic custom"
      (not (contains (xp_capture ()) "web_fetch_202")
       && contains (xp_capture ()) "custom fetch"
       && contains (xp_capture ()) {|"input_schema"|}
       && contains (xp_capture ()) {|"url"|}
       && contains reply "ant hello");
    (* near-miss schema (exact url marker plus an extra
       call-input property) is not the synthesised
       declaration and stays custom *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"web_fetch","description":"Web fetch tool","parameters":{"type":"object","properties":{"url":{"type":"string","description":"URL to fetch (Anthropic web_fetch_20250910)"},"prompt":{"type":"string"}},"required":["url"]}}}],"messages":[{"role":"user","content":"fetch it"}]}|}
    in
    check "xp near-miss web fetch schema -> custom"
      (not
         (contains (xp_capture ())
            {|"type": "web_fetch_20250910"|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* synthesised shape without the required url is
       not recognised either *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"web_fetch","description":"Web fetch tool","parameters":{"type":"object","properties":{"url":{"type":"string","description":"URL to fetch (Anthropic web_fetch_20250910)"}}}}}],"messages":[{"role":"user","content":"fetch it"}]}|}
    in
    check "xp web fetch schema w/o required -> custom"
      (not
         (contains (xp_capture ())
            {|"type": "web_fetch_20250910"|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* unknown version marker is not recognised *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"web_fetch","description":"Web fetch tool","parameters":{"type":"object","properties":{"url":{"type":"string","description":"URL to fetch (Anthropic web_fetch_20250101)"}},"required":["url"]}}}],"messages":[{"role":"user","content":"fetch it"}]}|}
    in
    check "xp web fetch unknown version -> custom"
      (not
         (contains (xp_capture ())
            {|"type": "web_fetch_20250101"|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* versioned type under a wrong name is not the web
       fetch tool and gets no synthesised declaration *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"web_fetch_20250910","name":"fetch_web","max_uses":2}],"messages":[{"role":"user","content":"fetch it"}]}|}
    in
    check "xp web fetch wrong name -> not synthesised"
      (contains (a2c_capture ()) {|"name": "fetch_web"|}
       && not
            (contains (a2c_capture ())
               "Call with a URL string only")
       && not
            (contains (a2c_capture ())
               "Fetch the full content")
       && contains reply "hello text");
    (* same-protocol Anthropic passthrough is verbatim *)
    let reply = post_messages "ant1" anthropic_web_fetch in
    check "xp web fetch anthropic passthrough verbatim"
      (reply = anthropic_web_fetch);

    (* Anthropic code execution tool (types
       code_execution_20250522 legacy Python-only,
       code_execution_20250825 Bash + file operations,
       code_execution_20260120 REPL persistence +
       programmatic tool calling, code_execution_20260521
       same runtime with the 90-second cell limit in the
       description, name code_execution): a server tool
       needing no beta header upstream on the current
       versions (the legacy code-execution-2025-05-22 /
       code-execution-2025-08-25 headers remain valid
       opt-ins). The definition requires no additional
       parameters -- both fields are fixed -- beyond the
       generic cache_control / defer_loading / strict /
       allowed_callers; there is no description or
       input_schema. Current versions emit server_tool_use
       blocks named bash_code_execution (input {command})
       and text_editor_code_execution (input {command:
       view|create|str_replace, path, view_range?,
       file_text / old_str / new_str}), answered by
       bash_code_execution_tool_result /
       text_editor_code_execution_tool_result; the legacy
       version emits a server_tool_use named
       code_execution with input {code}, answered by
       code_execution_tool_result (covered above).
       Flattening the definition to a bare function named
       code_execution drops the version, so it rides the
       canonical form: verbatim definition kept,
       Chat/Responses/Gemini get a function declaration
       whose sub_tool property (legacy: code) carries the
       exact version in its description and whose
       remaining properties are the real call input, and
       a function declaration matching that schema
       exactly is recognised on re-entry and restored
       natively. A custom tool merely named
       code_execution and near-miss schemas are never
       rewritten *)
    let ce_schema type_ =
      {|{"type":"object","properties":{"sub_tool":{"type":"string","description":"Sub-tool to run (Anthropic |}
      ^ type_
      ^ {|)","enum":["bash_code_execution","text_editor_code_execution"]},"command":{"type":"string","description":"Shell command for bash_code_execution; view, create or str_replace for text_editor_code_execution"},"path":{"type":"string","description":"File or directory path for text_editor_code_execution"},"view_range":{"type":"array","items":{"type":"integer"},"description":"[start_line, end_line] for view; 1-indexed, end_line -1 means to end of file"},"file_text":{"type":"string","description":"File contents for create"},"old_str":{"type":"string","description":"Exact text to replace for str_replace"},"new_str":{"type":"string","description":"Replacement text for str_replace"}},"required":["sub_tool","command"]}|}
    in
    let anthropic_code_execution =
      {|{"model":"m1","max_tokens":64,"tools":[{"type":"code_execution_20260521","name":"code_execution","cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":"analyse data.csv"},{"role":"assistant","content":[{"type":"server_tool_use","id":"srvtoolu_ce","name":"bash_code_execution","input":{"command":"ls -la"}},{"type":"bash_code_execution_tool_result","tool_use_id":"srvtoolu_ce","content":{"type":"bash_code_execution_result","stdout":"data.csv config.json","stderr":"","return_code":0}}]},{"role":"user","content":"continue"}]}|}
    in
    let reply =
      post_path "a2c1" "/v1/messages"
        anthropic_code_execution
    in
    check "xp code execution tool -> chat declaration"
      (contains (a2c_capture ()) {|"name": "code_execution"|}
       && contains (a2c_capture ()) "Code execution tool"
       && contains (a2c_capture ())
            "Sub-tool to run (Anthropic \
             code_execution_20260521)"
       && contains (a2c_capture ())
            {|"bash_code_execution"|}
       && contains (a2c_capture ())
            {|"text_editor_code_execution"|}
       && contains (a2c_capture ()) {|"sub_tool"|}
       && contains (a2c_capture ()) {|"view_range"|}
       && contains (a2c_capture ()) {|"file_text"|}
       && contains (a2c_capture ()) {|"old_str"|}
       && contains (a2c_capture ()) {|"required": [|}
       && not
            (contains (a2c_capture ())
               {|"type": "code_execution_20260521"|})
       && contains (a2c_capture ()) "ls -la"
       && contains (a2c_capture ()) "data.csv config.json"
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages"
        anthropic_code_execution
    in
    check "xp code execution tool -> responses decl"
      (contains (xp_capture ()) {|"name": "code_execution"|}
       && contains (xp_capture ()) "Code execution tool"
       && contains (xp_capture ())
            "Sub-tool to run (Anthropic \
             code_execution_20260521)"
       && contains (xp_capture ()) {|"sub_tool"|}
       && contains (xp_capture ()) {|"file_text"|}
       && not
            (contains (xp_capture ())
               {|"type": "code_execution_20260521"|})
       && contains (xp_capture ()) "data.csv config.json"
       && contains reply "resp hello");
    let reply =
      post_path "xpgem1" "/v1/messages"
        anthropic_code_execution
    in
    check "xp code execution tool -> gemini declaration"
      (contains (xp_capture ()) {|"functionDeclarations"|}
       && contains (xp_capture ()) {|"name": "code_execution"|}
       && contains (xp_capture ()) "Code execution tool"
       && contains (xp_capture ()) {|"sub_tool"|}
       && contains (xp_capture ()) {|"file_text"|}
       && not
            (contains (xp_capture ())
               {|"type": "code_execution_20260521"|})
       && contains (xp_capture ()) "data.csv config.json"
       && contains reply "gem hello");
    (* streaming legacy request carries the Python code
       declaration at its own version *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"tools":[{"type":"code_execution_20250522","name":"code_execution"}],"messages":[{"role":"user","content":"compute it"}]}|}
    in
    check "xp code execution legacy -> chat stream decl"
      (contains (a2c_capture ()) {|"name": "code_execution"|}
       && contains (a2c_capture ())
            "Python code to run (Anthropic \
             code_execution_20250522)"
       && contains (a2c_capture ()) {|"required": [|}
       && contains reply "event: message_start");
    (* function form re-entry restores the native
       definition at the version the sub_tool description
       carries; the call itself carries the sub-tool
       input *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"code_execution","description":"Code execution tool","parameters":|}
        ^ ce_schema "code_execution_20260120"
        ^ {|}}],"messages":[{"role":"user","content":"analyse it"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_ce0","type":"function","function":{"name":"code_execution","arguments":"{\"sub_tool\":\"bash_code_execution\",\"command\":\"ls -la\"}"}}]},{"role":"tool","tool_call_id":"call_ce0","content":"data.csv config.json"}]}|})
    in
    check "xp code execution fn -> anthropic native"
      (contains (xp_capture ())
         {|"type": "code_execution_20260120"|}
       && contains (xp_capture ()) {|"name": "code_execution"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) "ls -la"
       && contains (xp_capture ()) "data.csv config.json"
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","tools":[{"type":"function","name":"code_execution","description":"Code execution tool","parameters":|}
        ^ ce_schema "code_execution_20250825"
        ^ {|}],"input":[{"type":"message","role":"user","content":"analyse it"},{"type":"function_call","call_id":"call_ce0","name":"code_execution","arguments":"{\"sub_tool\":\"text_editor_code_execution\",\"command\":\"view\",\"path\":\"config.json\"}"},{"type":"function_call_output","call_id":"call_ce0","output":"config body"}]}|})
    in
    check "xp code execution responses fn -> anthropic"
      (contains (xp_capture ())
         {|"type": "code_execution_20250825"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) "config.json"
       && contains (xp_capture ()) "config body"
       && contains reply "ant hello");
    (* legacy code-only schema restores the legacy
       definition, no invented sub-tools *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"code_execution","description":"Code execution tool","parameters":{"type":"object","properties":{"code":{"type":"string","description":"Python code to run (Anthropic code_execution_20250522)"}},"required":["code"]}}}],"messages":[{"role":"user","content":"compute it"}]}|}
    in
    check "xp code execution legacy fn -> anthropic"
      (contains (xp_capture ())
         {|"type": "code_execution_20250522"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* tolerated Anthropic definition on a Chat request
       restores verbatim, generic fields included *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"code_execution_20250825","name":"code_execution","cache_control":{"type":"ephemeral"},"defer_loading":true,"strict":true,"allowed_callers":["direct"]}],"messages":[{"role":"user","content":"analyse it"}]}|}
    in
    check "xp code execution definition verbatim"
      (contains (xp_capture ())
         {|"type": "code_execution_20250825"|}
       && contains (xp_capture ()) {|"cache_control"|}
       && contains (xp_capture ()) {|"defer_loading": true|}
       && contains (xp_capture ()) {|"strict": true|}
       && contains (xp_capture ()) {|"allowed_callers": [|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* a custom tool merely named code_execution keeps
       its own description/schema on every wire *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"code_execution","description":"custom runner","parameters":{"type":"object","properties":{"code":{"type":"string"}},"required":["code"]}}}],"messages":[{"role":"user","content":"run it"}]}|}
    in
    check "xp custom code_execution tool -> custom"
      (not (contains (xp_capture ()) "code_execution_202")
       && contains (xp_capture ()) "custom runner"
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* near-miss schema (exact sub_tool marker plus an
       extra call-input property) is not the synthesised
       declaration and stays custom *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"code_execution","description":"Code execution tool","parameters":{"type":"object","properties":{"sub_tool":{"type":"string","description":"Sub-tool to run (Anthropic code_execution_20250825)","enum":["bash_code_execution","text_editor_code_execution"]},"command":{"type":"string","description":"Shell command for bash_code_execution; view, create or str_replace for text_editor_code_execution"},"prompt":{"type":"string"}},"required":["sub_tool","command"]}}}],"messages":[{"role":"user","content":"analyse it"}]}|})
    in
    check "xp near-miss code execution schema -> custom"
      (not
         (contains (xp_capture ())
            {|"type": "code_execution_20250825"|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* synthesised shape without the required fields is
       not recognised either *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"code_execution","description":"Code execution tool","parameters":|}
        ^ {|{"type":"object","properties":{"sub_tool":{"type":"string","description":"Sub-tool to run (Anthropic code_execution_20250825)","enum":["bash_code_execution","text_editor_code_execution"]},"command":{"type":"string","description":"Shell command for bash_code_execution; view, create or str_replace for text_editor_code_execution"}}}|}
        ^ {|}}],"messages":[{"role":"user","content":"analyse it"}]}|})
    in
    check "xp code execution schema w/o required"
      (not
         (contains (xp_capture ())
            {|"type": "code_execution_20250825"|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* unknown version marker is not recognised *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"code_execution","description":"Code execution tool","parameters":|}
        ^ ce_schema "code_execution_20250101"
        ^ {|}}],"messages":[{"role":"user","content":"analyse it"}]}|})
    in
    check "xp code execution unknown version -> custom"
      (not
         (contains (xp_capture ())
            {|"type": "code_execution_20250101"|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* versioned type under a wrong name is not the code
       execution tool and gets no synthesised
       declaration *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"code_execution_20250825","name":"run_code"}],"messages":[{"role":"user","content":"analyse it"}]}|}
    in
    check "xp code execution wrong name -> not synth"
      (contains (a2c_capture ()) {|"name": "run_code"|}
       && not
            (contains (a2c_capture ()) "Sub-tool to run")
       && not
            (contains (a2c_capture ()) "Code execution tool")
       && contains reply "hello text");
    (* same-protocol Anthropic passthrough is verbatim *)
    let reply =
      post_messages "ant1" anthropic_code_execution
    in
    check "xp code execution anthropic passthrough"
      (reply = anthropic_code_execution);


    (* OpenAI Responses video understanding: the
       video_read tool {type:video_read,
       execution:client|server} (no name) reads
       input_video_reference blocks in user messages
       ({type, execution, file_id for server / video_id
       for client, prompt_cache_breakpoint}); the model
       answers with video_metadata_call / video_read_call
       items and *_call_output items carry metadata or
       timestamped frames/audio back. Cross-protocol the
       definition rides as a synthesised function
       declaration (execution as definition
       configuration, the read request as call input),
       the reference and call/output items ride verbatim
       (Chat annotation, Anthropic/Gemini visible), and
       the Responses emit restores all of them natively.
       A custom tool merely named video_read, a near-miss
       schema, and a sourceless reference are never
       rewritten/carried *)
    let vr_schema execution =
      {|{"type":"object","properties":{"execution":{"type":"string","description":"Video read execution mode (OpenAI Responses video_read); definition configuration, not call input","enum":["|}
      ^ execution
      ^ {|"]},"file_id":{"type":"string","description":"Uploaded video file ID (server execution)"},"video_id":{"type":"string","description":"Local video identifier (client execution)"},"start_seconds":{"type":"number","description":"Interval start in seconds"},"end_seconds":{"type":"number","description":"Interval end in seconds (exclusive)"},"modalities":{"type":"array","description":"Modalities to return: frames and/or audio","items":{"type":"string","enum":["frames","audio"]}},"frames":{"type":"object","description":"Frame sampling, resizing, and crop options","properties":{"fps":{"type":"number","description":"Frame sampling rate in frames per second"},"size":{"type":"object","description":"Output frame dimensions in pixels after cropping","properties":{"width":{"type":"integer","description":"Width in pixels"},"height":{"type":"integer","description":"Height in pixels"}}},"crop":{"type":"object","description":"Crop rectangle in source pixels from the top-left corner, applied before resizing","properties":{"x":{"type":"integer","description":"Crop left in source pixels"},"y":{"type":"integer","description":"Crop top in source pixels"},"width":{"type":"integer","description":"Crop width in source pixels"},"height":{"type":"integer","description":"Crop height in source pixels"}}}}},"compression":{"type":"number","description":"Frame compression"}}}|}
    in
    let vr_reference =
      {|{"type":"input_video_reference","execution":"client","video_id":"checkout","prompt_cache_breakpoint":{"mode":"explicit","ttl":"30m"}}|}
    in
    let vr_items =
      {|{"type":"video_metadata_call","id":"vm1","call_id":"call_vm1","execution":"client","video_id":"checkout"},{"type":"video_metadata_call_output","id":"vmo1","call_id":"call_vm1","execution":"client","output":{"duration_seconds":12.5,"has_audio":true,"height":720,"width":1280,"source_fps":30}},{"type":"video_read_call","id":"vr0","call_id":"call_vr0","status":"completed","execution":"client","video_id":"checkout","start_seconds":1,"end_seconds":3,"modalities":["frames","audio"],"frames":{"fps":2,"size":{"width":768,"height":432},"crop":{"x":0,"y":0,"width":1280,"height":720}},"compression":0.8},{"type":"video_read_call_output","id":"vro0","call_id":"call_vr0","execution":"client","status":"completed","output":{"frames":[{"timestamp_seconds":1.5,"image_url":"data:image/jpeg;base64,AAAA"}],"audio":{"start_seconds":1,"audio_url":"data:audio/wav;base64,BBBB"}}}|}
    in
    let vr_responses_request =
      {|{"model":"m1","tools":[{"type":"video_read","execution":"client"}],"input":[{"role":"user","content":[|}
      ^ vr_reference
      ^ {|,{"type":"input_text","text":"what happens?"}]},|}
      ^ vr_items ^ {|]}|}
    in
    (* responses inbound -> chat: function declaration,
       reference/call/output as visible line + verbatim
       annotation *)
    let reply =
      post_path "a2c1" "/v1/responses" vr_responses_request
    in
    check "xp video_read responses -> chat declaration+items"
      (contains (a2c_capture ()) {|"name": "video_read"|}
       && contains (a2c_capture ())
            "Video read execution mode (OpenAI Responses video_read)"
       && contains (a2c_capture ()) {|"enum": [|}
       && contains (a2c_capture ()) {|"client"|}
       && contains (a2c_capture ())
            "[Video reference: checkout (client)]"
       && contains (a2c_capture ())
            {|"type": "input_video_reference"|}
       && contains (a2c_capture ())
            {|"prompt_cache_breakpoint"|}
       && contains (a2c_capture ()) "[Video metadata call:"
       && contains (a2c_capture ())
            {|"type": "video_metadata_call_output"|}
       && contains (a2c_capture ()) {|"duration_seconds"|}
       && contains (a2c_capture ()) "[Video read call:"
       && contains (a2c_capture ())
            {|"type": "video_read_call_output"|}
       && contains (a2c_capture ()) {|"timestamp_seconds"|}
       && contains reply "hello text");
    (* responses inbound -> anthropic: function
       declaration (never the Responses definition),
       visible lines with every field shown *)
    let reply =
      post_path "xpant1" "/v1/responses" vr_responses_request
    in
    check "xp video_read responses -> anthropic visible"
      (contains (xp_capture ()) {|"name": "video_read"|}
       && contains (xp_capture ()) {|"input_schema"|}
       && not
            (contains (xp_capture ())
               {|"type": "video_read", "execution"|})
       && contains (xp_capture ())
            "[Video reference: checkout (client)]"
       && contains (xp_capture ()) "prompt_cache_breakpoint"
       && contains (xp_capture ()) "video_metadata_call"
       && contains (xp_capture ()) "duration_seconds"
       && contains (xp_capture ()) "video_read_call_output"
       && contains (xp_capture ()) "timestamp_seconds"
       && contains reply "ant hello");
    (* responses inbound -> gemini: function declaration,
       visible text parts *)
    let reply =
      post_path "xpgem1" "/v1/responses" vr_responses_request
    in
    check "xp video_read responses -> gemini visible"
      (contains (xp_capture ()) {|"functionDeclarations"|}
       && contains (xp_capture ()) {|"name": "video_read"|}
       && contains (xp_capture ())
            "[Video reference: checkout (client)]"
       && contains (xp_capture ()) "prompt_cache_breakpoint"
       && contains (xp_capture ()) "video_read_call"
       && contains (xp_capture ()) "timestamp_seconds"
       && contains reply "gem hello");
    (* chat inbound function form -> responses: native
       definition restored, reference and call/output
       items restored as native block/items *)
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"video_read","description":"Video read tool","parameters":|}
        ^ vr_schema "server"
        ^ {|}}],"messages":[{"role":"user","content":[|}
        ^ {|{"type":"input_video_reference","execution":"server","file_id":"file-abc123","prompt_cache_breakpoint":{"mode":"explicit","ttl":"12h"}},{"type":"text","text":"what happens?"}]}]}|})
    in
    check "xp video_read chat fn -> responses native restore"
      (contains (xp_capture ()) {|"type": "video_read"|}
       && contains (xp_capture ()) {|"execution": "server"|}
       && not (contains (xp_capture ()) {|"parameters"|})
       && contains (xp_capture ())
            {|"type": "input_video_reference"|}
       && contains (xp_capture ()) {|"file_id": "file-abc123"|}
       && contains (xp_capture ())
            {|"prompt_cache_breakpoint"|}
       && contains reply "resp hello");
    (* anthropic inbound tolerated definition + blocks
       -> responses native; call/output content blocks
       restore as top-level items in order *)
    let reply =
      post_path "xpresp1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"tools":[{"type":"video_read","execution":"client"}],"messages":[{"role":"user","content":[|}
        ^ vr_reference
        ^ {|,{"type":"text","text":"what happens?"}]},{"role":"assistant","content":[{"type":"video_read_call","id":"vr0","call_id":"call_vr0","status":"completed","execution":"client","video_id":"checkout","start_seconds":1,"end_seconds":3,"modalities":["frames"]}]},{"role":"user","content":[{"type":"video_read_call_output","id":"vro0","call_id":"call_vr0","execution":"client","status":"completed","output":{"frames":[{"timestamp_seconds":1.5,"image_url":"data:image/jpeg;base64,AAAA"}]}}]}]}|})
    in
    check "xp video_read anthropic -> responses native items"
      (contains (xp_capture ()) {|"type": "video_read"|}
       && contains (xp_capture ()) {|"execution": "client"|}
       && contains (xp_capture ())
            {|"type": "input_video_reference"|}
       && contains (xp_capture ())
            {|"type": "video_read_call", "id": "vr0"|}
       && contains (xp_capture ())
            {|"type": "video_read_call_output", "id": "vro0"|}
       && contains (xp_capture ()) {|"timestamp_seconds"|}
       && contains reply "resp hello");
    (* anthropic inbound -> chat (a2c path): declaration
       plus annotation-carried reference *)
    let reply =
      post_path "a2c1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"tools":[{"type":"video_read","execution":"server"}],"messages":[{"role":"user","content":[{"type":"input_video_reference","execution":"server","file_id":"file-abc123"},{"type":"text","text":"what happens?"}]}]}|})
    in
    check "xp video_read anthropic -> chat declaration"
      (contains (a2c_capture ()) {|"name": "video_read"|}
       && contains (a2c_capture ()) {|"server"|}
       && contains (a2c_capture ())
            "[Video reference: file-abc123 (server)]"
       && contains (a2c_capture ())
            {|"type": "input_video_reference"|}
       && contains reply "hello text");
    (* tool-result nested reference/read output: chat
       follow-up carries the annotation, responses tool
       output carries the native blocks, anthropic
       tool_result carries visible text *)
    let reply =
      post_path "a2c1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"tools":[{"name":"read","description":"Read","input_schema":{"type":"object"}}],"messages":[{"role":"assistant","content":[{"type":"tool_use","id":"toolu_vr","name":"read","input":{}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_vr","content":[|}
        ^ vr_reference
        ^ {|,{"type":"video_read_call_output","id":"vro0","call_id":"call_vr0","execution":"client","status":"completed","output":"diagnostic: no frames"}]}]}]}|})
    in
    check "xp video reference tool-result -> chat follow-up"
      (contains (a2c_capture ())
            "[Video reference: checkout (client)]"
       && contains (a2c_capture ())
            {|"type": "input_video_reference"|}
       && contains (a2c_capture ())
            "diagnostic: no frames"
       && contains reply "hello text");
    let reply =
      post_path "xpresp1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"tools":[{"name":"read","description":"Read","input_schema":{"type":"object"}}],"messages":[{"role":"assistant","content":[{"type":"tool_use","id":"toolu_vr","name":"read","input":{}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_vr","content":[|}
        ^ vr_reference ^ {|]}]}]}|})
    in
    check "xp video reference tool-result -> responses output"
      (contains (xp_capture ())
            {|"type": "function_call_output"|}
       && contains (xp_capture ())
            {|"type": "input_video_reference"|}
       && contains (xp_capture ()) {|"video_id": "checkout"|}
       && contains reply "resp hello");
    (* custom tool merely named video_read stays custom
       on the responses wire *)
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"video_read","description":"custom reader","parameters":{"type":"object","properties":{"path":{"type":"string"}}}}}],"messages":[{"role":"user","content":"read it"}]}|}
    in
    check "xp custom video_read tool -> responses custom"
      (contains (xp_capture ()) {|"type": "function"|}
       && contains (xp_capture ()) "custom reader"
       && contains (xp_capture ()) {|"parameters"|}
       && not (contains (xp_capture ()) {|"execution"|})
       && contains reply "resp hello");
    (* near-miss schema (synthesised shape plus an extra
       property) is not recognised *)
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"video_read","description":"Video read tool","parameters":|}
        ^ {|{"type":"object","properties":{"execution":{"type":"string","description":"Video read execution mode (OpenAI Responses video_read); definition configuration, not call input","enum":["client"]},"limit":{"type":"integer"}}}|}
        ^ {|}}],"messages":[{"role":"user","content":"read it"}]}|})
    in
    check "xp near-miss video_read schema -> custom"
      (contains (xp_capture ()) {|"type": "function"|}
       && contains (xp_capture ()) {|"parameters"|}
       && contains reply "resp hello");
    (* definition with an execution that is neither
       client nor server is not synthesised *)
    let reply =
      post_path "a2c1" "/v1/responses"
        {|{"model":"m1","tools":[{"type":"video_read","execution":"bogus"}],"input":"read it"}|}
    in
    check "xp video_read bogus execution -> not synthesised"
      (not (contains (a2c_capture ()) "video_read")
       && contains reply "hello text");
    (* sourceless reference is not the documented shape
       and is not carried *)
    let reply =
      post_path "a2c1" "/v1/responses"
        {|{"model":"m1","input":[{"role":"user","content":[{"type":"input_video_reference","execution":"client"},{"type":"input_text","text":"what happens?"}]}]}|}
    in
    check "xp sourceless video reference -> not carried"
      (not
         (contains (a2c_capture ())
            "input_video_reference")
       && contains (a2c_capture ()) "what happens?"
       && contains reply "hello text");
    (* same-protocol responses passthrough is verbatim *)
    let reply =
      post_path "xpchatresp" "/v1/responses"
        vr_responses_request
    in
    check "xp video_read responses passthrough verbatim"
      (contains (xp_capture ())
         {|"type": "input_video_reference"|}
       && contains (xp_capture ()) {|"type": "video_read"|}
       && contains reply "resp hello");
    (* result path: upstream video_read_call/output
       items surface as plain line + verbatim annotation
       (chat/responses) or visible (anthropic) *)
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"video-read-probe"}]}|}
    in
    check "xp responses result video_read -> chat annotations"
      (contains reply "[Video read call:"
       && contains reply "[Video read call output:"
       && contains reply {|"type":"video_read_call"|}
       && contains reply {|"type":"video_read_call_output"|}
       && contains reply {|"timestamp_seconds"|}
       && contains reply "resp hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"video-read-probe"}]}|}
    in
    check "xp anthropic result video_read -> chat annotations"
      (contains reply "[Video read call:"
       && contains reply {|"type":"video_read_call"|}
       && contains reply {|"call_id":"call_vr1"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"video-read-probe"}]}|}
    in
    check "xp chat result video_read -> anthropic visible"
      (contains reply "[Video read call:"
       && contains reply "video_read_call"
       && contains reply "cite hello");
    let reply =
      post_path "xpgem1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"video-read-probe"}]}|}
    in
    check "xp gemini result video_read -> chat annotations"
      (contains reply "[Video read call:"
       && contains reply {|"type":"video_read_call"|}
       && contains reply "gem hello");
    (* stream path: responses output_item.done only
       (added does not duplicate), anthropic
       content_block_start, chat delta part, gemini part *)
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"video-read-probe"}]}|}
    in
    check "xp responses stream video_read -> chat annotations"
      (contains reply "[Video read call:"
       && contains reply {|"type":"video_read_call"|}
       && contains reply {|"type":"video_read_call_output"|}
       && contains reply {|"content":"Hel"|});
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","stream":true,"input":"video-read-probe"}|}
    in
    check "xp anthropic stream video_read -> responses ann."
      (contains reply "response.output_text.annotation.added"
       && contains reply {|"type":"video_read_call"|}
       && contains reply "[Video read call:"
       && contains reply "ant hello");
    let reply =
      post_path "a2ccite1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":"video-read-probe"}]}|}
    in
    check "xp chat stream video_read -> anthropic visible"
      (contains reply "[Video read call:"
       && contains reply "video_read_call"
       && contains reply "cite hello");
    let reply =
      post_path "xpgem1" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"video-read-probe"}]}|}
    in
    check "xp gemini stream video_read -> chat annotations"
      (contains reply "[Video read call:"
       && contains reply {|"type":"video_read_call"|}
       && contains reply "gem hello");

    (* Anthropic text editor tool: client-side, schema-less
       definitions {type:text_editor_<date>, name:...}. The
       20241022/20250124 versions are named
       str_replace_editor and carry view/create/
       str_replace/insert/undo_edit (insert text rides
       new_str); 20250429 renames the tool to
       str_replace_based_edit_tool, drops undo_edit and
       gives insert its own insert_text; 20250728 is
       otherwise identical and adds the optional
       max_characters definition field capping view
       output. Ordinary tool_use/tool_result blocks ride
       the generic paths; each definition must survive:
       Chat/Responses/Gemini get the equivalent function
       declaration for that version, the Anthropic emit
       restores the exact version verbatim (cache_control
       and max_characters included), a function declaration
       matching a synthesised schema restores that exact
       version, and a custom tool merely sharing the name
       is never rewritten *)
    let editor_old_schema version =
      {|{"type":"object","properties":{"command":{"type":"string","description":"The command to run (Anthropic |}
      ^ version
      ^ {|)","enum":["view","create","str_replace","insert","undo_edit"]},"path":{"type":"string","description":"Absolute path to the file or directory"},"view_range":{"type":"array","items":{"type":"integer"},"description":"[start_line, end_line] for view; 1-indexed, end_line -1 means to end of file; files only, not directories"},"file_text":{"type":"string","description":"File contents for create"},"old_str":{"type":"string","description":"Exact text to replace for str_replace (must match exactly, including whitespace and indentation)"},"new_str":{"type":"string","description":"Replacement text for str_replace (omit to delete old_str); text to insert for insert"},"insert_line":{"type":"integer","description":"Insert after this line (0 = beginning of file)"}},"required":["command","path"]}|}
    in
    let editor_new_schema version =
      {|{"type":"object","properties":{"command":{"type":"string","description":"The command to run (Anthropic |}
      ^ version
      ^ {|)","enum":["view","create","str_replace","insert"]},"path":{"type":"string","description":"Absolute path to the file or directory"},"view_range":{"type":"array","items":{"type":"integer"},"description":"[start_line, end_line] for view; 1-indexed, end_line -1 means to end of file; files only, not directories"},"file_text":{"type":"string","description":"File contents for create"},"old_str":{"type":"string","description":"Exact text to replace for str_replace (must match exactly, including whitespace and indentation)"},"new_str":{"type":"string","description":"Replacement text for str_replace"},"insert_line":{"type":"integer","description":"Insert after this line (0 = beginning of file)"},"insert_text":{"type":"string","description":"Text to insert for insert"}},"required":["command","path"]}|}
    in
    let anthropic_editor =
      {|{"model":"m1","max_tokens":64,"tools":[{"type":"text_editor_20250124","name":"str_replace_editor","cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":"fix it"},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_ed0","name":"str_replace_editor","input":{"command":"view","path":"/tmp/x.txt","view_range":[1,2]}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_ed0","content":"1: old line"}]},{"role":"user","content":"continue"}]}|}
    in
    let reply = post_path "a2c1" "/v1/messages" anthropic_editor in
    check "xp editor 20250124 -> chat function declaration"
      (contains (a2c_capture ()) {|"name": "str_replace_editor"|}
       && contains (a2c_capture ()) "Text editor tool"
       && contains (a2c_capture ()) {|"undo_edit"|}
       && contains (a2c_capture ()) {|"view_range"|}
       && contains (a2c_capture ()) {|"insert_line"|}
       && not (contains (a2c_capture ()) {|"insert_text"|})
       && not
            (contains (a2c_capture ())
               {|"type": "text_editor_20250124"|})
       && contains (a2c_capture ())
            {|\"command\":\"view\",\"path\":\"/tmp/x.txt\"|}
       && contains (a2c_capture ()) "1: old line"
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_editor
    in
    check "xp editor 20250124 -> responses declaration"
      (contains (xp_capture ()) {|"name": "str_replace_editor"|}
       && contains (xp_capture ()) "Text editor tool"
       && contains (xp_capture ()) {|"undo_edit"|}
       && contains (xp_capture ()) {|"type": "function_call"|}
       && contains (xp_capture ()) "1: old line"
       && contains reply "resp hello");
    let reply = post_path "xpgem1" "/v1/messages" anthropic_editor in
    check "xp editor 20250124 -> gemini declaration"
      (contains (xp_capture ()) {|"functionDeclarations"|}
       && contains (xp_capture ()) {|"name": "str_replace_editor"|}
       && contains (xp_capture ()) "Text editor tool"
       && contains (xp_capture ()) {|"undo_edit"|}
       && contains (xp_capture ()) {|"functionCall"|}
       && contains (xp_capture ()) {|"command": "view"|}
       && contains (xp_capture ()) {|"functionResponse"|}
       && contains (xp_capture ()) "1: old line"
       && contains reply "gem hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"text_editor_20241022","name":"str_replace_editor"}],"messages":[{"role":"user","content":"fix it"}]}|}
    in
    check "xp editor 20241022 -> chat declaration with undo"
      (contains (a2c_capture ()) {|"name": "str_replace_editor"|}
       && contains (a2c_capture ()) "text_editor_20241022"
       && contains (a2c_capture ()) {|"undo_edit"|}
       && not (contains (a2c_capture ()) {|"insert_text"|})
       && contains reply "hello text");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"text_editor_20250429","name":"str_replace_based_edit_tool"}],"messages":[{"role":"user","content":"fix it"}]}|}
    in
    check "xp editor 20250429 -> chat declaration no undo"
      (contains (a2c_capture ())
         {|"name": "str_replace_based_edit_tool"|}
       && contains (a2c_capture ()) "text_editor_20250429"
       && contains (a2c_capture ()) {|"insert_text"|}
       && not (contains (a2c_capture ()) "undo_edit")
       && contains reply "hello text");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"text_editor_20250728","name":"str_replace_based_edit_tool","max_characters":10000,"cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":"fix it"}]}|}
    in
    check "xp editor 20250728 -> chat declaration max_chars"
      (contains (a2c_capture ())
         {|"name": "str_replace_based_edit_tool"|}
       && contains (a2c_capture ()) "text_editor_20250728"
       && contains (a2c_capture ()) {|"insert_text"|}
       && not (contains (a2c_capture ()) "undo_edit")
       && contains (a2c_capture ())
            "Truncate view output to at most 10000 characters"
       && contains reply "hello text");
    (* function form re-entry restores the exact version
       the schema came from, not a sibling version *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"str_replace_editor","description":"Text editor tool","parameters":|}
        ^ editor_old_schema "text_editor_20250124"
        ^ {|}}],"messages":[{"role":"user","content":"fix it"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_ed0","type":"function","function":{"name":"str_replace_editor","arguments":"{\"command\":\"undo_edit\",\"path\":\"/tmp/x.txt\"}"}}]},{"role":"tool","tool_call_id":"call_ed0","content":"edit undone"}]}|})
    in
    check "xp editor old fn -> anthropic 20250124 restore"
      (contains (xp_capture ()) {|"type": "text_editor_20250124"|}
       && contains (xp_capture ()) {|"name": "str_replace_editor"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) {|"command": "undo_edit"|}
       && contains (xp_capture ()) "edit undone"
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"str_replace_editor","description":"Text editor tool","parameters":|}
        ^ editor_old_schema "text_editor_20241022"
        ^ {|}}],"messages":[{"role":"user","content":"fix it"}]}|})
    in
    check "xp editor old fn -> anthropic 20241022 restore"
      (contains (xp_capture ()) {|"type": "text_editor_20241022"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","tools":[{"type":"function","name":"str_replace_based_edit_tool","description":"Text editor tool","parameters":|}
        ^ editor_new_schema "text_editor_20250728"
        ^ {|}],"input":[{"type":"message","role":"user","content":"fix it"},{"type":"function_call","call_id":"call_ed0","name":"str_replace_based_edit_tool","arguments":"{\"command\":\"insert\",\"path\":\"/tmp/x.txt\",\"insert_line\":0,\"insert_text\":\"header\"}"},{"type":"function_call_output","call_id":"call_ed0","output":"inserted"}]}|})
    in
    check "xp editor new fn -> anthropic 20250728 restore"
      (contains (xp_capture ()) {|"type": "text_editor_20250728"|}
       && contains (xp_capture ())
            {|"name": "str_replace_based_edit_tool"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) {|"insert_text": "header"|}
       && contains (xp_capture ()) "inserted"
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"str_replace_based_edit_tool","description":"Text editor tool","parameters":|}
        ^ editor_new_schema "text_editor_20250429"
        ^ {|}}],"messages":[{"role":"user","content":"fix it"}]}|})
    in
    check "xp editor new fn -> anthropic 20250429 restore"
      (contains (xp_capture ()) {|"type": "text_editor_20250429"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* tolerated Anthropic definition on a Chat request
       restores verbatim, max_characters and cache_control
       included *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"text_editor_20250728","name":"str_replace_based_edit_tool","max_characters":10000,"cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":"fix it"}]}|}
    in
    check "xp editor definition verbatim -> anthropic"
      (contains (xp_capture ()) {|"type": "text_editor_20250728"|}
       && contains (xp_capture ()) {|"max_characters": 10000|}
       && contains (xp_capture ()) {|"cache_control"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* custom tools merely sharing an editor name keep
       their own description/schema on every wire *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"str_replace_based_edit_tool","description":"custom editor","parameters":{"type":"object","properties":{"script":{"type":"string"}}}}}],"messages":[{"role":"user","content":"edit it"}]}|}
    in
    check "xp custom editor tool -> anthropic stays custom"
      (not (contains (xp_capture ()) "text_editor_202")
       && contains (xp_capture ()) "custom editor"
       && contains (xp_capture ()) {|"input_schema"|}
       && contains (xp_capture ()) {|"script"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"name":"str_replace_editor","description":"custom editor","input_schema":{"type":"object","properties":{"script":{"type":"string"}}}}],"messages":[{"role":"user","content":"edit it"}]}|}
    in
    check "xp custom editor tool -> chat stays custom"
      (contains (a2c_capture ()) "custom editor"
       && contains (a2c_capture ()) {|"script"|}
       && not (contains (a2c_capture ()) "undo_edit")
       && contains reply "hello text");
    (* near-miss schema (new schema without insert_text)
       is not the synthesised declaration *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"str_replace_based_edit_tool","description":"edit files","parameters":{"type":"object","properties":{"command":{"type":"string","enum":["view","create","str_replace","insert"]},"path":{"type":"string"}}}}}],"messages":[{"role":"user","content":"edit it"}]}|}
    in
    check "xp near-miss editor schema -> anthropic custom"
      (not (contains (xp_capture ()) "text_editor_202")
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* versioned type under the wrong era's name is not
       that editor and gets no synthesised declaration *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"text_editor_20250124","name":"str_replace_based_edit_tool"},{"type":"text_editor_20250728","name":"str_replace_editor"}],"messages":[{"role":"user","content":"edit it"}]}|}
    in
    check "xp editor type wrong name -> chat not synthesised"
      (contains (a2c_capture ())
         {|"name": "str_replace_based_edit_tool"|}
       && contains (a2c_capture ()) {|"name": "str_replace_editor"|}
       && not (contains (a2c_capture ()) "undo_edit")
       && not (contains (a2c_capture ()) "Text editor tool")
       && contains reply "hello text");
    (* undo_edit call and error tool_result stay visible *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"text_editor_20250124","name":"str_replace_editor"}],"messages":[{"role":"assistant","content":[{"type":"tool_use","id":"toolu_ed0","name":"str_replace_editor","input":{"command":"undo_edit","path":"/tmp/x.txt"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_ed0","content":"edit undone"}]},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_ed1","name":"str_replace_editor","input":{"command":"str_replace","path":"/tmp/x.txt","old_str":"missing"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_ed1","is_error":true,"content":"old_str not found in /tmp/x.txt"}]}]}|}
    in
    check "xp editor undo+error tool_result -> chat visible"
      (contains (a2c_capture ()) {|\"command\":\"undo_edit\"|}
       && contains (a2c_capture ()) "edit undone"
       && contains (a2c_capture ()) "old_str not found in /tmp/x.txt"
       && contains reply "hello text");
    (* same-protocol Anthropic passthrough is verbatim *)
    let editor_passthrough =
      {|{"model":"m1","max_tokens":64,"tools":[{"type":"text_editor_20250728","name":"str_replace_based_edit_tool","max_characters":10000}],"messages":[{"role":"user","content":"fix it"}]}|}
    in
    let reply = post_messages "ant1" editor_passthrough in
    check "xp editor tool anthropic passthrough verbatim"
      (reply = editor_passthrough);
    (* result path: upstream editor tool_use surfaces as a
       function call / tool_use with the command object
       intact *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"editor-result-probe"}]}|}
    in
    check "xp anthropic result editor -> chat tool call"
      (contains reply {|"name":"str_replace_based_edit_tool"|}
       && contains reply {|\"command\":\"str_replace\"|}
       && contains reply {|\"old_str\":\"old\"|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","input":"editor-result-probe"}|}
    in
    check "xp anthropic result editor -> responses call"
      (contains reply {|"type":"function_call"|}
       && contains reply {|"name":"str_replace_based_edit_tool"|}
       && contains reply {|\"command\":\"str_replace\"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"editor-result-probe"}]}|}
    in
    check "xp chat result editor -> anthropic tool_use"
      (contains reply {|"type":"tool_use"|}
       && contains reply {|"name":"str_replace_based_edit_tool"|}
       && contains reply {|"command":"create"|}
       && contains reply {|"file_text":"editor body"|}
       && contains reply "hello text");
    (* stream path: input_json_delta fragments assemble
       into the editor command on both wires *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"editor-result-probe"}]}|}
    in
    check "xp anthropic stream editor -> chat fragments"
      (contains reply {|"name":"str_replace_based_edit_tool"|}
       && contains reply {|\"old_str\":\"ol|}
       && contains reply {|d\",\"new_str\":\"new\"}|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":"editor-result-probe"}]}|}
    in
    check "xp chat stream editor -> anthropic fragments"
      (contains reply {|"type":"tool_use"|}
       && contains reply {|"name":"str_replace_based_edit_tool"|}
       && contains reply "input_json_delta"
       && contains reply {|\"file_|}
       && contains reply {|text\":\"editor body\"}|});

    (* Anthropic computer use tool: client-side,
       schema-less definitions {type:computer_<date>,
       name:computer, display_width_px, display_height_px,
       optional display_number; computer_20251124 adds
       optional enable_zoom}. computer_20241022 carries
       key/type/mouse_move/left_click/left_click_drag/
       right_click/middle_click/double_click/screenshot/
       cursor_position over action/coordinate/text;
       computer_20250124 adds triple_click/scroll/wait/
       hold_key/left_mouse_down/left_mouse_up and
       start_coordinate/scroll_direction/scroll_amount/
       duration; computer_20251124 adds the zoom action
       over region only when enable_zoom is true.
       Ordinary tool_use/tool_result blocks ride the
       generic paths; each definition must survive:
       Chat/Responses/Gemini get the equivalent function
       declaration for that version with the display
       geometry in the description, the Anthropic emit
       restores the exact version verbatim (display
       fields, enable_zoom and cache_control included),
       a function declaration matching a synthesised
       schema and carrying the display geometry in its
       description restores that exact version with its
       display fields, and a custom tool merely named
       computer is never rewritten *)
    let computer_old_schema =
      {|{"type":"object","properties":{"action":{"type":"string","description":"The action to perform (Anthropic computer_20241022)","enum":["key","type","mouse_move","left_click","left_click_drag","right_click","middle_click","double_click","screenshot","cursor_position"]},"coordinate":{"type":"array","items":{"type":"integer"},"description":"[x, y] pixel coordinate, origin top-left; required for mouse_move and left_click_drag, used by click actions"},"text":{"type":"string","description":"Text to type for type; key or key combination for key (e.g. Return, ctrl+s)"}},"required":["action"]}|}
    in
    let computer_new_schema version zoom =
      {|{"type":"object","properties":{"action":{"type":"string","description":"The action to perform (Anthropic |}
      ^ version
      ^ {|)","enum":["key","type","mouse_move","left_click","left_click_drag","right_click","middle_click","double_click","triple_click","screenshot","cursor_position","scroll","wait","hold_key","left_mouse_down","left_mouse_up"|}
      ^ (if zoom then {|,"zoom"|} else "")
      ^ {|]},"coordinate":{"type":"array","items":{"type":"integer"},"description":"[x, y] pixel coordinate, origin top-left; optional for clicks and scroll (defaults to current cursor position), required for mouse_move and the end of left_click_drag"},"text":{"type":"string","description":"Text to type for type; key or key combination for key/hold_key (e.g. Return, ctrl+s); modifier keys to hold during click, drag or scroll (e.g. shift, ctrl+shift)"},"start_coordinate":{"type":"array","items":{"type":"integer"},"description":"[x, y] pixel coordinate where left_click_drag starts"},"scroll_direction":{"type":"string","description":"Direction to scroll for scroll","enum":["up","down","left","right"]},"scroll_amount":{"type":"integer","description":"Number of scroll-wheel clicks for scroll"},"duration":{"type":"number","description":"Seconds to wait for wait, or to hold the key for hold_key"}|}
      ^ (if zoom then
           {|,"region":{"type":"array","items":{"type":"integer"},"description":"[x0, y0, x1, y1] region to inspect for zoom"}|}
         else "")
      ^ {|},"required":["action"]}|}
    in
    let anthropic_computer =
      {|{"model":"m1","max_tokens":64,"tools":[{"type":"computer_20250124","name":"computer","display_width_px":1280,"display_height_px":800,"display_number":1,"cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":"open the browser"},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_comp0","name":"computer","input":{"action":"left_click","coordinate":[10,20],"text":"shift"}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_comp0","content":"clicked"}]},{"role":"user","content":"continue"}]}|}
    in
    let reply = post_path "a2c1" "/v1/messages" anthropic_computer in
    check "xp computer 20250124 -> chat function declaration"
      (contains (a2c_capture ()) {|"name": "computer"|}
       && contains (a2c_capture ()) "Computer use tool"
       && contains (a2c_capture ()) {|"triple_click"|}
       && contains (a2c_capture ()) {|"scroll_direction"|}
       && contains (a2c_capture ()) {|"hold_key"|}
       && contains (a2c_capture ()) {|"start_coordinate"|}
       && not (contains (a2c_capture ()) {|"zoom"|})
       && contains (a2c_capture ())
            "Display resolution is 1280x800 pixels \
             (display_width_px=1280, \
             display_height_px=800, display_number=1)."
       && not
            (contains (a2c_capture ())
               {|"type": "computer_20250124"|})
       && contains (a2c_capture ())
            {|\"action\":\"left_click\",\"coordinate\":[10,20]|}
       && contains (a2c_capture ()) "clicked"
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_computer
    in
    check "xp computer 20250124 -> responses declaration"
      (contains (xp_capture ()) {|"name": "computer"|}
       && contains (xp_capture ()) "Computer use tool"
       && contains (xp_capture ()) {|"triple_click"|}
       && contains (xp_capture ()) "display_width_px=1280"
       && contains (xp_capture ()) {|"type": "function_call"|}
       && contains (xp_capture ()) "clicked"
       && contains reply "resp hello");
    let reply = post_path "xpgem1" "/v1/messages" anthropic_computer in
    check "xp computer 20250124 -> gemini declaration"
      (contains (xp_capture ()) {|"functionDeclarations"|}
       && contains (xp_capture ()) {|"name": "computer"|}
       && contains (xp_capture ()) "Computer use tool"
       && contains (xp_capture ()) {|"triple_click"|}
       && contains (xp_capture ()) "display_width_px=1280"
       && contains (xp_capture ()) {|"functionCall"|}
       && contains (xp_capture ()) {|"action": "left_click"|}
       && contains (xp_capture ()) {|"functionResponse"|}
       && contains (xp_capture ()) "clicked"
       && contains reply "gem hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"computer_20241022","name":"computer","display_width_px":1024,"display_height_px":768}],"messages":[{"role":"user","content":"open it"}]}|}
    in
    check "xp computer 20241022 -> chat declaration old actions"
      (contains (a2c_capture ()) {|"name": "computer"|}
       && contains (a2c_capture ()) "computer_20241022"
       && contains (a2c_capture ()) {|"cursor_position"|}
       && contains (a2c_capture ()) "display_width_px=1024"
       && not (contains (a2c_capture ()) "triple_click")
       && not (contains (a2c_capture ()) "scroll_direction")
       && not (contains (a2c_capture ()) "display_number=")
       && contains reply "hello text");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"computer_20251124","name":"computer","display_width_px":1920,"display_height_px":1080,"enable_zoom":true}],"messages":[{"role":"user","content":"open it"}]}|}
    in
    check "xp computer 20251124 zoom -> chat declaration"
      (contains (a2c_capture ()) {|"name": "computer"|}
       && contains (a2c_capture ()) "computer_20251124"
       && contains (a2c_capture ()) {|"zoom"|}
       && contains (a2c_capture ()) {|"region"|}
       && contains (a2c_capture ()) "enable_zoom=true"
       && contains reply "hello text");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"computer_20251124","name":"computer","display_width_px":1920,"display_height_px":1080}],"messages":[{"role":"user","content":"open it"}]}|}
    in
    check "xp computer 20251124 no zoom -> chat declaration"
      (contains (a2c_capture ()) {|"name": "computer"|}
       && contains (a2c_capture ()) "computer_20251124"
       && not (contains (a2c_capture ()) {|"zoom"|})
       && not (contains (a2c_capture ()) {|"region"|})
       && not (contains (a2c_capture ()) "enable_zoom")
       && contains reply "hello text");
    (* function form re-entry restores the exact version
       and its display fields, not a bare definition *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"computer","description":"Computer use tool. Display resolution is 1280x800 pixels (display_width_px=1280, display_height_px=800, display_number=1).","parameters":|}
        ^ computer_new_schema "computer_20250124" false
        ^ {|}}],"messages":[{"role":"user","content":"open it"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_comp0","type":"function","function":{"name":"computer","arguments":"{\"action\":\"scroll\",\"scroll_direction\":\"down\",\"scroll_amount\":3}"}}]},{"role":"tool","tool_call_id":"call_comp0","content":"scrolled"}]}|})
    in
    check "xp computer fn -> anthropic 20250124 restore"
      (contains (xp_capture ()) {|"type": "computer_20250124"|}
       && contains (xp_capture ()) {|"name": "computer"|}
       && contains (xp_capture ()) {|"display_width_px": 1280|}
       && contains (xp_capture ()) {|"display_height_px": 800|}
       && contains (xp_capture ()) {|"display_number": 1|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) {|"action": "scroll"|}
       && contains (xp_capture ()) "scrolled"
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","tools":[{"type":"function","name":"computer","description":"Computer use tool. Display resolution is 1920x1080 pixels (display_width_px=1920, display_height_px=1080, enable_zoom=true).","parameters":|}
        ^ computer_new_schema "computer_20251124" true
        ^ {|}],"input":[{"type":"message","role":"user","content":"read it"},{"type":"function_call","call_id":"call_comp0","name":"computer","arguments":"{\"action\":\"zoom\",\"region\":[0,0,100,50]}"},{"type":"function_call_output","call_id":"call_comp0","output":"zoomed"}]}|})
    in
    check "xp computer zoom fn -> anthropic 20251124 restore"
      (contains (xp_capture ()) {|"type": "computer_20251124"|}
       && contains (xp_capture ()) {|"display_width_px": 1920|}
       && contains (xp_capture ()) {|"enable_zoom": true|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) {|"action": "zoom"|}
       && contains (xp_capture ()) "zoomed"
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"computer","description":"Computer use tool. Display resolution is 1024x768 pixels (display_width_px=1024, display_height_px=768).","parameters":|}
        ^ computer_old_schema
        ^ {|}}],"messages":[{"role":"user","content":"open it"}]}|})
    in
    check "xp computer fn -> anthropic 20241022 restore"
      (contains (xp_capture ()) {|"type": "computer_20241022"|}
       && contains (xp_capture ()) {|"display_width_px": 1024|}
       && not (contains (xp_capture ()) {|"display_number"|})
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* tolerated Anthropic definition on a Chat request
       restores verbatim, display fields, enable_zoom and
       cache_control included *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"computer_20251124","name":"computer","display_width_px":1920,"display_height_px":1080,"display_number":2,"enable_zoom":false,"cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":"open it"}]}|}
    in
    check "xp computer definition verbatim -> anthropic"
      (contains (xp_capture ()) {|"type": "computer_20251124"|}
       && contains (xp_capture ()) {|"display_width_px": 1920|}
       && contains (xp_capture ()) {|"display_number": 2|}
       && contains (xp_capture ()) {|"enable_zoom": false|}
       && contains (xp_capture ()) {|"cache_control"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* custom tools merely named computer keep their own
       description/schema on every wire *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"computer","description":"custom computer","parameters":{"type":"object","properties":{"script":{"type":"string"}}}}}],"messages":[{"role":"user","content":"run it"}]}|}
    in
    check "xp custom computer tool -> anthropic stays custom"
      (not (contains (xp_capture ()) "computer_202")
       && contains (xp_capture ()) "custom computer"
       && contains (xp_capture ()) {|"input_schema"|}
       && contains (xp_capture ()) {|"script"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"name":"computer","description":"custom computer","input_schema":{"type":"object","properties":{"script":{"type":"string"}}}}],"messages":[{"role":"user","content":"run it"}]}|}
    in
    check "xp custom computer tool -> chat stays custom"
      (contains (a2c_capture ()) "custom computer"
       && contains (a2c_capture ()) {|"script"|}
       && not (contains (a2c_capture ()) "Computer use tool")
       && contains reply "hello text");
    (* near-miss schema is not the synthesised declaration *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"computer","description":"Computer use tool. Display resolution is 1280x800 pixels (display_width_px=1280, display_height_px=800).","parameters":{"type":"object","properties":{"action":{"type":"string","enum":["screenshot"]}}}}}],"messages":[{"role":"user","content":"open it"}]}|}
    in
    check "xp near-miss computer schema -> anthropic custom"
      (not (contains (xp_capture ()) {|"type": "computer_202|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* exact schema without display geometry cannot
       restore a valid native definition *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"computer","description":"Computer use tool","parameters":|}
        ^ computer_new_schema "computer_20250124" false
        ^ {|}}],"messages":[{"role":"user","content":"open it"}]}|})
    in
    check "xp computer fn no display -> anthropic custom"
      (not (contains (xp_capture ()) {|"type": "computer_202|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* zoom schema with enable_zoom off is inconsistent *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"computer","description":"Computer use tool. Display resolution is 1920x1080 pixels (display_width_px=1920, display_height_px=1080, enable_zoom=false).","parameters":|}
        ^ computer_new_schema "computer_20251124" true
        ^ {|}}],"messages":[{"role":"user","content":"open it"}]}|})
    in
    check "xp computer zoom fn zoom off -> anthropic custom"
      (not (contains (xp_capture ()) {|"type": "computer_202|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* a native definition missing its required display
       fields still synthesises, without geometry *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"computer_20250124","name":"computer"}],"messages":[{"role":"user","content":"open it"}]}|}
    in
    check "xp computer no display fields -> chat declaration"
      (contains (a2c_capture ()) "Computer use tool"
       && contains (a2c_capture ()) {|"triple_click"|}
       && not (contains (a2c_capture ()) "display_width_px=")
       && contains reply "hello text");
    (* duplicated geometry fields do not restore *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"computer","description":"Computer use tool (display_width_px=1280, display_width_px=640, display_height_px=800).","parameters":|}
        ^ computer_new_schema "computer_20250124" false
        ^ {|}}],"messages":[{"role":"user","content":"open it"}]}|})
    in
    check "xp computer fn dup display -> anthropic custom"
      (not (contains (xp_capture ()) {|"type": "computer_202|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* versioned type under a wrong name is not that
       computer tool and gets no synthesised declaration *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"computer_20250124","name":"desktop","display_width_px":1280,"display_height_px":800}],"messages":[{"role":"user","content":"open it"}]}|}
    in
    check "xp computer type wrong name -> chat not synthesised"
      (contains (a2c_capture ()) {|"name": "desktop"|}
       && not (contains (a2c_capture ()) "Computer use tool")
       && not (contains (a2c_capture ()) "triple_click")
       && contains reply "hello text");
    (* error tool_result stays visible *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"computer_20250124","name":"computer","display_width_px":1280,"display_height_px":800}],"messages":[{"role":"assistant","content":[{"type":"tool_use","id":"toolu_comp0","name":"computer","input":{"action":"left_click","coordinate":[9999,20]}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_comp0","is_error":true,"content":"coordinate out of bounds"}]}]}|}
    in
    check "xp computer error tool_result -> chat visible"
      (contains (a2c_capture ())
         {|\"action\":\"left_click\",\"coordinate\":[9999,20]|}
       && contains (a2c_capture ()) "coordinate out of bounds"
       && contains reply "hello text");
    (* same-protocol Anthropic passthrough is verbatim *)
    let computer_passthrough =
      {|{"model":"m1","max_tokens":64,"tools":[{"type":"computer_20251124","name":"computer","display_width_px":1920,"display_height_px":1080,"enable_zoom":true}],"messages":[{"role":"user","content":"open it"}]}|}
    in
    let reply = post_messages "ant1" computer_passthrough in
    check "xp computer tool anthropic passthrough verbatim"
      (reply = computer_passthrough);
    (* result path: upstream computer tool_use surfaces
       as a function call / tool_use with the action
       object intact *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"computer-result-probe"}]}|}
    in
    check "xp anthropic result computer -> chat tool call"
      (contains reply {|"name":"computer"|}
       && contains reply {|\"action\":\"left_click\"|}
       && contains reply {|\"coordinate\":[10,20]|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","input":"computer-result-probe"}|}
    in
    check "xp anthropic result computer -> responses call"
      (contains reply {|"type":"function_call"|}
       && contains reply {|"name":"computer"|}
       && contains reply {|\"action\":\"left_click\"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"computer-result-probe"}]}|}
    in
    check "xp chat result computer -> anthropic tool_use"
      (contains reply {|"type":"tool_use"|}
       && contains reply {|"name":"computer"|}
       && contains reply {|"action":"screenshot"|}
       && contains reply "hello text");
    (* stream path: input_json_delta fragments assemble
       into the computer action on both wires *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"computer-result-probe"}]}|}
    in
    check "xp anthropic stream computer -> chat fragments"
      (contains reply {|"name":"computer"|}
       && contains reply {|\"coordinate\":[10,|}
       && contains reply {|20],\"text\":\"shift\"}|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":"computer-result-probe"}]}|}
    in
    check "xp chat stream computer -> anthropic fragments"
      (contains reply {|"type":"tool_use"|}
       && contains reply {|"name":"computer"|}
       && contains reply "input_json_delta"
       && contains reply {|\"action\":\"screenshot\"|});

    (* Anthropic computer toolset (type
       computer_toolset_20260801, the stable successor of
       computer_20251124/20250124 above): a client toolset
       needing no beta header upstream. The entry carries
       no name and no display fields; optional configs
       (per-member enabled/defer_loading, zoom enabled by
       default), cache_control and allowed_callers
       (["direct"] only) are its only parameters. Claude
       calls one of 17 members (screenshot, zoom,
       left_click, right_click, middle_click,
       double_click, triple_click, left_click_drag,
       mouse_move, left_mouse_down, left_mouse_up,
       cursor_position, scroll, type, key with repeat
       1-100, hold_key, wait) as a tool_use block whose
       name is the member, carrying toolset_name computer
       and an input with no action field, often several
       in one batch turn; every tool_result echoes
       toolset_name. The entry has no name to flatten to,
       so cross-protocol it rides the canonical form as a
       function named computer_toolset (the type stem, as
       video_read) whose required action property is the
       member name and carries the exact version, whose
       remaining properties are the member inputs, and
       whose configs/allowed_callers properties carry the
       definition configuration exactly. Member tool_use
       blocks become computer_toolset calls with the
       member as action, and computer_toolset calls
       become member blocks again on the Anthropic wire,
       tool_result toolset_name included. A custom tool
       merely named computer_toolset, a near-miss schema,
       an unknown version marker, a toolset entry
       carrying a name, and a member-named tool_use
       without toolset_name are never rewritten *)
    let cts_schema version extra =
      {|{"type":"object","properties":{"action":{"type":"string","description":"Member action to perform (Anthropic |}
      ^ version
      ^ {|)","enum":["screenshot","zoom","left_click","right_click","middle_click","double_click","triple_click","left_click_drag","mouse_move","left_mouse_down","left_mouse_up","cursor_position","scroll","type","key","hold_key","wait"]},"coordinate":{"type":"array","items":{"type":"integer"},"description":"[x, y] pixel coordinate, origin top-left; required for mouse_move and the end of left_click_drag, optional for clicks and scroll (defaults to current cursor position)"},"text":{"type":"string","description":"Text to type for type; key or key combination for key/hold_key (e.g. Return, ctrl+s); modifier keys to hold during click, drag or scroll (e.g. shift, ctrl+shift)"},"start_coordinate":{"type":"array","items":{"type":"integer"},"description":"[x, y] pixel coordinate where left_click_drag starts"},"scroll_direction":{"type":"string","description":"Direction to scroll for scroll","enum":["up","down","left","right"]},"scroll_amount":{"type":"integer","description":"Number of scroll-wheel clicks for scroll"},"duration":{"type":"number","description":"Seconds to wait for wait, or to hold the key for hold_key"},"region":{"type":"array","items":{"type":"integer"},"description":"[x0, y0, x1, y1] region to inspect for zoom"},"repeat":{"type":"integer","description":"Times to press the key for key (1 to 100, default 1)","minimum":1,"maximum":100}|}
      ^ extra
      ^ {|},"required":["action"]}|}
    in
    let cts_configs_extra =
      {|,"configs":{"type":"object","description":"Per-member computer toolset configuration (Anthropic computer_toolset_20260801); definition configuration, not call input","enum":[{"zoom":{"enabled":false}}]}|}
    in
    let anthropic_toolset =
      {|{"model":"m1","max_tokens":64,"tools":[{"type":"computer_toolset_20260801","configs":{"zoom":{"enabled":false}},"cache_control":{"type":"ephemeral"}}],"messages":[{"role":"user","content":"open the browser"},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_cts0","name":"left_click","toolset_name":"computer","input":{"coordinate":[10,20],"text":"shift"}},{"type":"tool_use","id":"toolu_cts1","name":"key","toolset_name":"computer","input":{"text":"Return","repeat":3}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_cts0","toolset_name":"computer","content":"clicked"},{"type":"tool_result","tool_use_id":"toolu_cts1","toolset_name":"computer","is_error":true,"content":"Not executed: an earlier computer action in this turn failed."}]},{"role":"user","content":"continue"}]}|}
    in
    let reply =
      post_path "a2c1" "/v1/messages" anthropic_toolset
    in
    check "xp computer toolset -> chat declaration+batch"
      (contains (a2c_capture ()) {|"name": "computer_toolset"|}
       && contains (a2c_capture ())
            "Member action to perform (Anthropic \
             computer_toolset_20260801)"
       && contains (a2c_capture ()) {|"screenshot"|}
       && contains (a2c_capture ()) {|"zoom"|}
       && contains (a2c_capture ()) {|"triple_click"|}
       && contains (a2c_capture ()) {|"repeat"|}
       && contains (a2c_capture ()) {|"configs"|}
       && contains (a2c_capture ()) {|"enabled": false|}
       && not
            (contains (a2c_capture ())
               {|"type": "computer_toolset_20260801"|})
       && contains (a2c_capture ())
            {|\"action\":\"left_click\"|}
       && contains (a2c_capture ())
            {|\"action\":\"key\",\"text\":\"Return\",\"repeat\":3|}
       && contains (a2c_capture ()) "clicked"
       && contains (a2c_capture ())
            "Not executed: an earlier computer action"
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_toolset
    in
    check "xp computer toolset -> responses declaration"
      (contains (xp_capture ()) {|"name": "computer_toolset"|}
       && contains (xp_capture ())
            "Member action to perform (Anthropic \
             computer_toolset_20260801)"
       && contains (xp_capture ()) {|"configs"|}
       && contains (xp_capture ()) {|"repeat"|}
       && not
            (contains (xp_capture ())
               {|"type": "computer_toolset_20260801"|})
       && contains (xp_capture ())
            {|\"action\":\"left_click\"|}
       && contains reply "resp hello");
    let reply =
      post_path "xpgem1" "/v1/messages" anthropic_toolset
    in
    check "xp computer toolset -> gemini declaration"
      (contains (xp_capture ()) {|"functionDeclarations"|}
       && contains (xp_capture ()) {|"name": "computer_toolset"|}
       && contains (xp_capture ()) {|"configs"|}
       && contains (xp_capture ()) {|"repeat"|}
       && not
            (contains (xp_capture ())
               {|"type": "computer_toolset_20260801"|})
       && contains reply "gem hello");
    (* bare entry: no configs property synthesised *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"computer_toolset_20260801"}],"messages":[{"role":"user","content":"open it"}]}|}
    in
    check "xp computer toolset bare -> chat declaration"
      (contains (a2c_capture ()) {|"name": "computer_toolset"|}
       && contains (a2c_capture ()) {|"zoom"|}
       && not (contains (a2c_capture ()) {|"configs"|})
       && contains reply "hello text");
    (* chat function form -> anthropic native restore,
       configs included, history call becomes a member
       block and its result echoes toolset_name *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"computer_toolset","description":"Computer toolset","parameters":|}
        ^ cts_schema "computer_toolset_20260801"
            cts_configs_extra
        ^ {|}}],"messages":[{"role":"user","content":"open it"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_cts0","type":"function","function":{"name":"computer_toolset","arguments":"{\"action\":\"scroll\",\"scroll_direction\":\"down\",\"scroll_amount\":3}"}}]},{"role":"tool","tool_call_id":"call_cts0","content":"scrolled"}]}|})
    in
    check "xp computer toolset fn -> anthropic restore+member"
      (contains (xp_capture ())
         {|"type": "computer_toolset_20260801"|}
       && contains (xp_capture ()) {|"configs"|}
       && contains (xp_capture ()) {|"enabled": false|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) {|"name": "scroll"|}
       && contains (xp_capture ())
            {|"toolset_name": "computer"|}
       && contains (xp_capture ())
            {|"scroll_direction": "down"|}
       && not
            (contains (xp_capture ())
               {|"name": "computer_toolset"|})
       && contains (xp_capture ()) "scrolled"
       && contains reply "ant hello");
    (* responses function form -> anthropic native
       restore with defer_loading configs and
       allowed_callers *)
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","tools":[{"type":"function","name":"computer_toolset","description":"Computer toolset","parameters":|}
        ^ cts_schema "computer_toolset_20260801"
            {|,"configs":{"type":"object","description":"Per-member computer toolset configuration (Anthropic computer_toolset_20260801); definition configuration, not call input","enum":[{"screenshot":{"defer_loading":true},"zoom":{"defer_loading":true}}]},"allowed_callers":{"type":"array","description":"Allowed callers (Anthropic computer_toolset_20260801); definition configuration, not call input","items":{"type":"string"},"enum":[["direct"]]}|}
        ^ {|}],"input":[{"role":"user","content":"read it"},{"type":"function_call","call_id":"call_cts0","name":"computer_toolset","arguments":"{\"action\":\"zoom\",\"region\":[0,0,100,50]}"},{"type":"function_call_output","call_id":"call_cts0","output":"zoomed"}]}|})
    in
    check "xp computer toolset resp fn -> anthropic restore"
      (contains (xp_capture ())
         {|"type": "computer_toolset_20260801"|}
       && contains (xp_capture ()) {|"defer_loading": true|}
       && contains (xp_capture ()) {|"allowed_callers"|}
       && contains (xp_capture ()) {|"direct"|}
       && contains (xp_capture ()) {|"name": "zoom"|}
       && contains (xp_capture ())
            {|"toolset_name": "computer"|}
       && contains (xp_capture ()) "zoomed"
       && contains reply "ant hello");
    (* tolerated Anthropic definition on a Chat request
       restores verbatim, configs, cache_control,
       allowed_callers and unknown fields included *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"computer_toolset_20260801","configs":{"zoom":{"enabled":false}},"allowed_callers":["direct"],"cache_control":{"type":"ephemeral"},"x_custom":1}],"messages":[{"role":"user","content":"open it"}]}|}
    in
    check "xp computer toolset definition verbatim"
      (contains (xp_capture ())
         {|"type": "computer_toolset_20260801"|}
       && contains (xp_capture ()) {|"enabled": false|}
       && contains (xp_capture ()) {|"allowed_callers"|}
       && contains (xp_capture ()) {|"cache_control"|}
       && contains (xp_capture ()) {|"x_custom": 1|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* custom tool merely named computer_toolset stays
       custom *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"computer_toolset","description":"custom toolset","parameters":{"type":"object","properties":{"script":{"type":"string"}}}}}],"messages":[{"role":"user","content":"run it"}]}|}
    in
    check "xp custom computer_toolset -> anthropic custom"
      (not (contains (xp_capture ()) "computer_toolset_20260801")
       && contains (xp_capture ()) "custom toolset"
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* near-miss schema is not the synthesised
       declaration *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"computer_toolset","description":"Computer toolset","parameters":{"type":"object","properties":{"action":{"type":"string","enum":["screenshot"]}},"required":["action"]}}}],"messages":[{"role":"user","content":"open it"}]}|}
    in
    check "xp near-miss toolset schema -> anthropic custom"
      (not (contains (xp_capture ()) "computer_toolset_20260801")
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* unknown version marker is not recognised *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"computer_toolset","description":"Computer toolset","parameters":|}
        ^ cts_schema "computer_toolset_20250101" ""
        ^ {|}}],"messages":[{"role":"user","content":"open it"}]}|})
    in
    check "xp toolset unknown version -> anthropic custom"
      (not (contains (xp_capture ()) "computer_toolset_20260801")
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* a toolset entry carrying a name (rejected
       upstream) is not that toolset and gets no
       synthesised declaration *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"computer_toolset_20260801","name":"computer","display_width_px":1280,"display_height_px":800}],"messages":[{"role":"user","content":"open it"}]}|}
    in
    check "xp toolset entry with name -> chat not synthesised"
      (contains (a2c_capture ()) {|"name": "computer"|}
       && not (contains (a2c_capture ()) "Member action")
       && contains reply "hello text");
    (* a member-named custom tool_use without
       toolset_name is never rewritten *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"name":"left_click","description":"custom click","input_schema":{"type":"object","properties":{"coordinate":{"type":"array"}}}}],"messages":[{"role":"assistant","content":[{"type":"tool_use","id":"toolu_c0","name":"left_click","input":{"coordinate":[1,2]}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_c0","content":"done"}]}]}|}
    in
    check "xp custom member-named tool_use stays custom"
      (contains (a2c_capture ()) {|"name": "left_click"|}
       && not (contains (a2c_capture ()) "computer_toolset")
       && contains reply "hello text");
    (* an unknown member name under toolset_name is not
       rewritten either *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"computer_toolset_20260801"}],"messages":[{"role":"assistant","content":[{"type":"tool_use","id":"toolu_c1","name":"fly","toolset_name":"computer","input":{"height":3}}]},{"role":"user","content":[{"type":"tool_result","tool_use_id":"toolu_c1","toolset_name":"computer","content":"done"}]}]}|}
    in
    check "xp unknown toolset member stays as named"
      (contains (a2c_capture ()) {|"name": "fly"|}
       && contains reply "hello text");
    (* same-protocol Anthropic passthrough is verbatim *)
    let toolset_passthrough =
      {|{"model":"m1","max_tokens":64,"tools":[{"type":"computer_toolset_20260801","configs":{"zoom":{"enabled":false}}}],"messages":[{"role":"user","content":"open it"}]}|}
    in
    let reply = post_messages "ant1" toolset_passthrough in
    check "xp computer toolset anthropic passthrough"
      (reply = toolset_passthrough);
    (* result path: upstream member tool_use surfaces as
       a computer_toolset call with the member as action *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"computer-toolset-probe"}]}|}
    in
    check "xp anthropic result member -> chat tool call"
      (contains reply {|"name":"computer_toolset"|}
       && contains reply {|\"action\":\"left_click\"|}
       && contains reply {|\"coordinate\":[10,20]|}
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        {|{"model":"m1","input":"computer-toolset-probe"}|}
    in
    check "xp anthropic result member -> responses call"
      (contains reply {|"type":"function_call"|}
       && contains reply {|"name":"computer_toolset"|}
       && contains reply {|\"action\":\"left_click\"|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"messages":[{"role":"user","content":"computer-toolset-probe"}]}|}
    in
    check "xp chat result toolset -> anthropic member block"
      (contains reply {|"type":"tool_use"|}
       && contains reply {|"name":"key"|}
       && contains reply {|"toolset_name":"computer"|}
       && contains reply {|"repeat":3|}
       && not (contains reply {|"action"|})
       && contains reply "hello text");
    (* stream path: member input_json_delta fragments
       assemble into the computer_toolset action, and a
       streamed computer_toolset call becomes a member
       block *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"messages":[{"role":"user","content":"computer-toolset-probe"}]}|}
    in
    check "xp anthropic stream member -> chat call"
      (contains reply {|"name":"computer_toolset"|}
       && contains reply {|\"action\":\"left_click\"|}
       && contains reply {|\"coordinate\":[10,20]|}
       && contains reply "ant hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":"computer-toolset-probe"}]}|}
    in
    check "xp chat stream toolset -> anthropic member block"
      (contains reply {|"type":"tool_use"|}
       && contains reply {|"name":"key"|}
       && contains reply {|"toolset_name":"computer"|}
       && contains reply "input_json_delta"
       && contains reply {|\"repeat\":3|}
       && not (contains reply {|\"action\"|}));

    (* Anthropic tool search tool (types
       tool_search_tool_regex_20251119, name
       tool_search_tool_regex, and
       tool_search_tool_bm25_20251119, name
       tool_search_tool_bm25; the undated type aliases
       tool_search_tool_regex / tool_search_tool_bm25
       resolve to the latest dated version): a server
       tool needing no beta header upstream. The
       definition requires no additional parameters
       beyond the generic cache_control / strict /
       defer_loading / allowed_callers; there is no
       description or input_schema. Sibling tools carry
       defer_loading:true so only the search tool and
       non-deferred tools load up front (the search tool
       itself is never deferred, at least one tool stays
       non-deferred, and a deferred tool cannot carry
       cache_control). The executor emits a
       server_tool_use named after the variant with
       input {pattern, limit?} (regex, Python re.search
       patterns, case-insensitive, 200 characters max)
       or {query, limit?} (BM25 natural language, 500
       characters max), limit 1 to 10000 default 5, and
       the answer returns as a tool_search_tool_result
       (covered above). Flattening the definition to a
       bare function drops the variant/version, so it
       rides the canonical form: verbatim definition
       kept, Chat/Responses/Gemini get a function
       declaration whose pattern/query property carries
       the exact type in its description and whose limit
       property is the real call input, and a function
       declaration matching that schema exactly is
       recognised on re-entry and restored natively. A
       custom tool merely named tool_search_tool_regex,
       near-miss schemas, an unknown version marker and
       a mismatched type/name pair are never rewritten.
       Generic fields and sibling defer_loading survive
       only the verbatim path, not a function round
       trip *)
    let ts_regex_schema type_ =
      {|{"type":"object","properties":{"pattern":{"type":"string","description":"Python regex pattern matched case-insensitively against tool names, descriptions, argument names and argument descriptions; maximum 200 characters (Anthropic |}
      ^ type_
      ^ {|)","maxLength":200},"limit":{"type":"integer","description":"Maximum matching tools to return (1 to 10000, default 5)","minimum":1,"maximum":10000}},"required":["pattern"]}|}
    in
    let ts_bm25_schema type_ =
      {|{"type":"object","properties":{"query":{"type":"string","description":"Natural language search query matched against tool names, descriptions, argument names and argument descriptions; maximum 500 characters (Anthropic |}
      ^ type_
      ^ {|)","maxLength":500},"limit":{"type":"integer","description":"Maximum matching tools to return (1 to 10000, default 5)","minimum":1,"maximum":10000}},"required":["query"]}|}
    in
    let anthropic_tool_search_regex =
      {|{"model":"m1","max_tokens":64,"tools":[{"type":"tool_search_tool_regex_20251119","name":"tool_search_tool_regex","cache_control":{"type":"ephemeral"}},{"name":"get_weather","description":"Get weather","input_schema":{"type":"object","properties":{"location":{"type":"string"}},"required":["location"]},"defer_loading":true}],"messages":[{"role":"user","content":"weather in Oslo?"},{"role":"assistant","content":[{"type":"server_tool_use","id":"srvtoolu_ts","name":"tool_search_tool_regex","input":{"pattern":"weather","limit":3}},{"type":"tool_search_tool_result","tool_use_id":"srvtoolu_ts","content":{"type":"tool_search_tool_search_result","tool_references":[{"type":"tool_reference","tool_name":"get_weather"}]}}]},{"role":"user","content":"continue"}]}|}
    in
    let reply =
      post_path "a2c1" "/v1/messages" anthropic_tool_search_regex
    in
    check "xp tool search regex tool -> chat declaration"
      (contains (a2c_capture ())
         {|"name": "tool_search_tool_regex"|}
       && contains (a2c_capture ())
            "Search the available tool catalog"
       && contains (a2c_capture ())
            "maximum 200 characters (Anthropic \
             tool_search_tool_regex_20251119)"
       && contains (a2c_capture ()) {|"pattern"|}
       && contains (a2c_capture ()) {|"limit"|}
       && contains (a2c_capture ()) {|"maxLength": 200|}
       && contains (a2c_capture ()) {|"required": [|}
       && not
            (contains (a2c_capture ())
               {|"type": "tool_search_tool_regex_20251119"|})
       && contains (a2c_capture ()) {|"name": "get_weather"|}
       && contains (a2c_capture ()) "weather"
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages"
        anthropic_tool_search_regex
    in
    check "xp tool search regex tool -> responses decl"
      (contains (xp_capture ())
         {|"name": "tool_search_tool_regex"|}
       && contains (xp_capture ())
            "Search the available tool catalog"
       && contains (xp_capture ()) {|"pattern"|}
       && contains (xp_capture ()) {|"limit"|}
       && not
            (contains (xp_capture ())
               {|"type": "tool_search_tool_regex_20251119"|})
       && contains (xp_capture ()) {|"name": "get_weather"|}
       && contains reply "resp hello");
    let anthropic_tool_search_bm25 =
      {|{"model":"m1","max_tokens":64,"tools":[{"type":"tool_search_tool_bm25_20251119","name":"tool_search_tool_bm25"},{"name":"search_docs","description":"Search docs","input_schema":{"type":"object","properties":{"q":{"type":"string"}}},"defer_loading":true}],"messages":[{"role":"user","content":"find the docs"}]}|}
    in
    let reply =
      post_path "xpgem1" "/v1/messages" anthropic_tool_search_bm25
    in
    check "xp tool search bm25 tool -> gemini declaration"
      (contains (xp_capture ()) {|"functionDeclarations"|}
       && contains (xp_capture ())
         {|"name": "tool_search_tool_bm25"|}
       && contains (xp_capture ())
            "Search the available tool catalog"
       && contains (xp_capture ())
            "maximum 500 characters (Anthropic \
             tool_search_tool_bm25_20251119)"
       && contains (xp_capture ()) {|"query"|}
       && contains (xp_capture ()) {|"limit"|}
       && contains (xp_capture ()) {|"maxLength": 500|}
       && not
            (contains (xp_capture ())
               {|"type": "tool_search_tool_bm25_20251119"|})
       && contains (xp_capture ()) {|"name": "search_docs"|}
       && contains reply "gem hello");
    (* streaming undated alias type carries the alias
       itself as the exact marker *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"stream":true,"tools":[{"type":"tool_search_tool_regex","name":"tool_search_tool_regex"}],"messages":[{"role":"user","content":"find tools"}]}|}
    in
    check "xp tool search undated alias -> chat stream decl"
      (contains (a2c_capture ())
         {|"name": "tool_search_tool_regex"|}
       && contains (a2c_capture ())
            "maximum 200 characters (Anthropic \
             tool_search_tool_regex)"
       && contains reply "event: message_start");
    (* function form re-entry restores the native
       definition at the type the pattern/query
       description carries *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"tool_search_tool_regex","description":"Tool search tool","parameters":|}
        ^ ts_regex_schema "tool_search_tool_regex_20251119"
        ^ {|}}],"messages":[{"role":"user","content":"weather?"},{"role":"assistant","content":null,"tool_calls":[{"id":"call_ts0","type":"function","function":{"name":"tool_search_tool_regex","arguments":"{\"pattern\":\"weather\",\"limit\":3}"}}]},{"role":"tool","tool_call_id":"call_ts0","content":"get_weather"}]}|})
    in
    check "xp tool search regex fn -> anthropic native"
      (contains (xp_capture ())
         {|"type": "tool_search_tool_regex_20251119"|}
       && contains (xp_capture ())
            {|"name": "tool_search_tool_regex"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) "weather"
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","tools":[{"type":"function","name":"tool_search_tool_bm25","description":"Tool search tool","parameters":|}
        ^ ts_bm25_schema "tool_search_tool_bm25_20251119"
        ^ {|}],"input":[{"type":"message","role":"user","content":"find docs"},{"type":"function_call","call_id":"call_ts1","name":"tool_search_tool_bm25","arguments":"{\"query\":\"weather forecast\"}"},{"type":"function_call_output","call_id":"call_ts1","output":"get_weather"}]}|})
    in
    check "xp tool search bm25 responses fn -> anthropic"
      (contains (xp_capture ())
         {|"type": "tool_search_tool_bm25_20251119"|}
       && contains (xp_capture ())
            {|"name": "tool_search_tool_bm25"|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains (xp_capture ()) "weather forecast"
       && contains reply "ant hello");
    (* undated alias schema restores the alias type, not
       an invented dated one *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"tool_search_tool_bm25","description":"Tool search tool","parameters":|}
        ^ ts_bm25_schema "tool_search_tool_bm25"
        ^ {|}}],"messages":[{"role":"user","content":"find tools"}]}|})
    in
    check "xp tool search alias fn -> anthropic alias"
      (contains (xp_capture ())
         {|"type": "tool_search_tool_bm25"|}
       && not
            (contains (xp_capture ())
               "tool_search_tool_bm25_20251119")
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* tolerated Anthropic definition on a Chat request
       restores verbatim, generic fields included *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"tool_search_tool_regex_20251119","name":"tool_search_tool_regex","cache_control":{"type":"ephemeral"},"defer_loading":false,"strict":true,"allowed_callers":["direct"]}],"messages":[{"role":"user","content":"find tools"}]}|}
    in
    check "xp tool search definition verbatim"
      (contains (xp_capture ())
         {|"type": "tool_search_tool_regex_20251119"|}
       && contains (xp_capture ()) {|"cache_control"|}
       && contains (xp_capture ()) {|"defer_loading": false|}
       && contains (xp_capture ()) {|"strict": true|}
       && contains (xp_capture ()) {|"allowed_callers": [|}
       && not (contains (xp_capture ()) {|"input_schema"|})
       && contains reply "ant hello");
    (* a custom tool merely named tool_search_tool_regex
       keeps its own description/schema *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"tool_search_tool_regex","description":"custom search","parameters":{"type":"object","properties":{"pattern":{"type":"string"}},"required":["pattern"]}}}],"messages":[{"role":"user","content":"find tools"}]}|}
    in
    check "xp custom tool_search_tool_regex -> custom"
      (not (contains (xp_capture ()) "tool_search_tool_regex_202")
       && contains (xp_capture ()) "custom search"
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* near-miss schema (exact pattern marker plus an
       extra property) stays custom *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"tool_search_tool_regex","description":"Tool search tool","parameters":{"type":"object","properties":{"pattern":{"type":"string","description":"Python regex pattern matched case-insensitively against tool names, descriptions, argument names and argument descriptions; maximum 200 characters (Anthropic tool_search_tool_regex_20251119)","maxLength":200},"limit":{"type":"integer","description":"Maximum matching tools to return (1 to 10000, default 5)","minimum":1,"maximum":10000},"scope":{"type":"string"}},"required":["pattern"]}}}],"messages":[{"role":"user","content":"find tools"}]}|}
    in
    check "xp near-miss tool search schema -> custom"
      (not
         (contains (xp_capture ())
            {|"type": "tool_search_tool_regex_20251119"|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* synthesised shape without required is not
       recognised either *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"tool_search_tool_bm25","description":"Tool search tool","parameters":{"type":"object","properties":{"query":{"type":"string","description":"Natural language search query matched against tool names, descriptions, argument names and argument descriptions; maximum 500 characters (Anthropic tool_search_tool_bm25_20251119)","maxLength":500},"limit":{"type":"integer","description":"Maximum matching tools to return (1 to 10000, default 5)","minimum":1,"maximum":10000}}}}}],"messages":[{"role":"user","content":"find tools"}]}|}
    in
    check "xp tool search schema w/o required -> custom"
      (not
         (contains (xp_capture ())
            {|"type": "tool_search_tool_bm25_20251119"|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* unknown version marker is not recognised *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","tools":[{"type":"function","function":{"name":"tool_search_tool_regex","description":"Tool search tool","parameters":|}
        ^ ts_regex_schema "tool_search_tool_regex_20250101"
        ^ {|}}],"messages":[{"role":"user","content":"find tools"}]}|})
    in
    check "xp tool search unknown version -> custom"
      (not
         (contains (xp_capture ())
            {|"type": "tool_search_tool_regex_20250101"|})
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* versioned type under a wrong name gets no
       synthesised declaration *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"tool_search_tool_regex_20251119","name":"search_tools"}],"messages":[{"role":"user","content":"find tools"}]}|}
    in
    check "xp tool search wrong name -> not synthesised"
      (contains (a2c_capture ()) {|"name": "search_tools"|}
       && not
            (contains (a2c_capture ())
               "Search the available tool catalog")
       && contains reply "hello text");
    (* mismatched variant pair (regex type, bm25 name)
       is not the tool search tool either *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"tools":[{"type":"tool_search_tool_regex_20251119","name":"tool_search_tool_bm25"}],"messages":[{"role":"user","content":"find tools"}]}|}
    in
    check "xp tool search mismatched pair -> not synth"
      (contains (a2c_capture ())
         {|"name": "tool_search_tool_bm25"|}
       && not
            (contains (a2c_capture ())
               "Search the available tool catalog")
       && contains reply "hello text");
    (* same-protocol Anthropic passthrough is verbatim *)
    let reply =
      post_messages "ant1" anthropic_tool_search_regex
    in
    check "xp tool search anthropic passthrough verbatim"
      (reply = anthropic_tool_search_regex);

    (* Anthropic container_upload: officially not a tool
       definition and not a server tool -- it is a content
       block {type:container_upload, file_id,
       cache_control?} referencing a Files API upload for
       the code execution container's input directory, used
       alongside the code_execution tool; no beta header is
       required now that the Files API is GA (the legacy
       files-api-2025-04-14 header remains a valid opt-in).
       There is no server_tool_use / result block for it.
       Flattening it away drops the file reference, so it
       rides the canonical form: Anthropic emit restores it
       natively (cache_control included), Chat/Responses
       flatten to a visible line carrying the block
       verbatim as an annotation, Gemini reads it out
       visibly, and an annotation / tolerated block on
       re-entry restores natively. A block without a
       file_id is not the documented shape and is never
       restored; a custom tool merely named
       container_upload stays custom. The top-level
       container request parameter is out of scope here *)
    let cu_block =
      {|{"type":"container_upload","file_id":"file_cu1","cache_control":{"type":"ephemeral","ttl":"1h"}}|}
    in
    let anthropic_cu =
      {|{"model":"m1","max_tokens":64,"tools":[{"type":"code_execution_20250825","name":"code_execution"}],"messages":[{"role":"user","content":[{"type":"text","text":"analyse the data"},|}
      ^ cu_block ^ {|]}]}|}
    in
    let reply = post_path "a2c1" "/v1/messages" anthropic_cu in
    check "xp container_upload -> chat visible + annotation"
      (contains (a2c_capture ()) "[Container upload: file_cu1]"
       && contains (a2c_capture ()) {|"annotations": [|}
       && contains (a2c_capture ())
            {|"type": "container_upload"|}
       && contains (a2c_capture ()) {|"file_id": "file_cu1"|}
       && contains (a2c_capture ()) "analyse the data"
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_cu
    in
    check "xp container_upload -> responses visible + ann."
      (contains (xp_capture ()) "[Container upload: file_cu1]"
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ())
            {|"type": "container_upload"|}
       && contains (xp_capture ()) {|"file_id": "file_cu1"|}
       && contains reply "resp hello");
    let reply = post_path "xpgem1" "/v1/messages" anthropic_cu in
    check "xp container_upload -> gemini visible"
      (contains (xp_capture ()) "[Container upload: file_cu1]"
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "gem hello");
    (* streaming request keeps the block on the chat wire *)
    let reply =
      post_path "a2c1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"stream":true,"messages":[{"role":"user","content":[|}
        ^ cu_block ^ {|]}]}|})
    in
    check "xp container_upload stream -> chat annotation"
      (contains (a2c_capture ()) "[Container upload: file_cu1]"
       && contains (a2c_capture ())
            {|"type": "container_upload"|}
       && contains reply "event: message_start");
    (* annotation re-entry restores the native block,
       cache_control included *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[{"type":"text","text":"[Container upload: file_cu1]","annotations":[|}
        ^ cu_block ^ {|]}]}]}|})
    in
    check "xp container_upload annotation -> anthropic native"
      (contains (xp_capture ())
         {|"type": "container_upload"|}
       && contains (xp_capture ()) {|"file_id": "file_cu1"|}
       && contains (xp_capture ()) {|"cache_control"|}
       && contains (xp_capture ()) {|"ttl": "1h"|}
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","input":[{"type":"message","role":"user","content":[{"type":"input_text","text":"[Container upload: file_cu1]","annotations":[|}
        ^ cu_block ^ {|]}]}]}|})
    in
    check "xp container_upload resp ann. -> anthropic native"
      (contains (xp_capture ())
         {|"type": "container_upload"|}
       && contains (xp_capture ()) {|"file_id": "file_cu1"|}
       && contains reply "ant hello");
    (* tolerated block on a Chat request restores natively *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[|}
        ^ cu_block
        ^ {|,{"type":"text","text":"analyse"}]}]}|})
    in
    check "xp container_upload block -> anthropic native"
      (contains (xp_capture ())
         {|"type": "container_upload"|}
       && contains (xp_capture ()) {|"file_id": "file_cu1"|}
       && contains (xp_capture ()) {|"cache_control"|}
       && contains reply "ant hello");
    (* no file_id: not the documented shape, never restored *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":[{"type":"text","text":"hi","annotations":[{"type":"container_upload"}]}]}]}|}
    in
    check "xp container_upload w/o file_id -> not native"
      (not
         (contains (xp_capture ())
            {|"type": "container_upload"|})
       && contains reply "ant hello");
    (* a custom tool merely named container_upload keeps
       its own description/schema (no such tool type) *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","tools":[{"type":"function","function":{"name":"container_upload","description":"custom upload","parameters":{"type":"object","properties":{"file_id":{"type":"string"}},"required":["file_id"]}}}],"messages":[{"role":"user","content":"upload it"}]}|}
    in
    check "xp custom container_upload tool -> custom"
      (contains (xp_capture ()) "custom upload"
       && contains (xp_capture ()) {|"input_schema"|}
       && contains reply "ant hello");
    (* same-protocol Anthropic passthrough is verbatim *)
    let reply = post_messages "ant1" anthropic_cu in
    check "xp container_upload anthropic passthrough verbatim"
      (reply = anthropic_cu);

    (* Anthropic top-level container parameter: officially
       ContainerParams {id?, skills?: [{type:
       anthropic|custom, skill_id, version?}] (max 20)} or
       a bare container-id string or null, for the code
       execution container (skills require the
       code_execution tool; container_upload blocks put
       Files API uploads into that same container). Chat /
       Responses / Gemini have no spelling for it (the
       Responses code_interpreter container is a different
       provider container), so it rides the canonical form
       verbatim: Anthropic emit restores it natively,
       Chat/Responses carry a visible line with the
       parameter verbatim as an annotation (re-entry
       restores the top-level parameter), Gemini reads it
       out visibly. A malformed container (bad skill entry,
       non-object/non-string) is not the documented shape
       and is never carried *)
    let container_param =
      {|{"id":"container_abc123","skills":[{"type":"anthropic","skill_id":"pptx","version":"20251013"},{"type":"custom","skill_id":"skill_01AbCd","version":"latest"}]}|}
    in
    let anthropic_container =
      {|{"model":"m1","max_tokens":64,"container":|}
      ^ container_param
      ^ {|,"tools":[{"type":"code_execution_20250825","name":"code_execution"}],"messages":[{"role":"user","content":"make slides"}]}|}
    in
    let reply =
      post_path "a2c1" "/v1/messages" anthropic_container
    in
    check "xp container -> chat visible + annotation"
      (contains (a2c_capture ()) "[Anthropic container:"
       && contains (a2c_capture ()) {|"annotations": [|}
       && contains (a2c_capture ()) {|"type": "container"|}
       && contains (a2c_capture ()) {|"id": "container_abc123"|}
       && contains (a2c_capture ()) {|"skill_id": "pptx"|}
       && contains (a2c_capture ()) {|"skill_id": "skill_01AbCd"|}
       && contains (a2c_capture ()) "make slides"
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages" anthropic_container
    in
    check "xp container -> responses visible + ann."
      (contains (xp_capture ()) "[Anthropic container:"
       && contains (xp_capture ()) {|"annotations": [|}
       && contains (xp_capture ()) {|"type": "container"|}
       && contains (xp_capture ()) {|"skill_id": "pptx"|}
       && contains reply "resp hello");
    let reply =
      post_path "xpgem1" "/v1/messages" anthropic_container
    in
    check "xp container -> gemini visible"
      (contains (xp_capture ()) "[Anthropic container:"
       && contains (xp_capture ()) "container_abc123"
       && contains (xp_capture ()) "pptx"
       && not (contains (xp_capture ()) {|"annotations"|})
       && contains reply "gem hello");
    let reply =
      post_path "a2c1" "/v1/messages"
        ({|{"model":"m1","max_tokens":64,"stream":true,"container":|}
         ^ container_param
         ^ {|,"messages":[{"role":"user","content":"hi"}]}|})
    in
    check "xp container stream -> chat annotation"
      (contains (a2c_capture ()) "[Anthropic container:"
       && contains (a2c_capture ()) {|"type": "container"|}
       && contains reply "event: message_start");
    (* annotation re-entry restores the top-level parameter,
       id and every skill verbatim, no visible line left *)
    let container_ann =
      {|{"type":"container","container":|} ^ container_param ^ "}"
    in
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        ({|{"model":"m1","messages":[{"role":"user","content":[{"type":"text","text":"[Anthropic container: x]","annotations":[|}
         ^ container_ann
         ^ {|]}]},{"role":"user","content":"make slides"}]}|})
    in
    check "xp container annotation -> anthropic native"
      (contains (xp_capture ()) {|"container": {|}
       && contains (xp_capture ()) {|"id": "container_abc123"|}
       && contains (xp_capture ()) {|"skill_id": "pptx"|}
       && contains (xp_capture ()) {|"version": "20251013"|}
       && contains (xp_capture ()) {|"skill_id": "skill_01AbCd"|}
       && not (contains (xp_capture ()) {|"annotations"|})
       && not (contains (xp_capture ()) "[Anthropic container:")
       && contains reply "ant hello");
    let reply =
      post_path "xpant1" "/v1/responses"
        ({|{"model":"m1","input":[{"type":"message","role":"user","content":[{"type":"input_text","text":"[Anthropic container: x]","annotations":[|}
         ^ container_ann
         ^ {|]}]},{"type":"message","role":"user","content":"make slides"}]}|})
    in
    check "xp container resp ann. -> anthropic native"
      (contains (xp_capture ()) {|"container": {|}
       && contains (xp_capture ()) {|"skill_id": "pptx"|}
       && not (contains (xp_capture ()) "[Anthropic container:")
       && contains reply "ant hello");
    (* bare container-id string form *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"container":"container_xyz789","messages":[{"role":"user","content":"continue"}]}|}
    in
    check "xp container string -> chat visible + ann."
      (contains (a2c_capture ()) "[Anthropic container:"
       && contains (a2c_capture ())
            {|"container": "container_xyz789"|}
       && contains reply "hello text");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":[{"type":"text","text":"[Anthropic container: x]","annotations":[{"type":"container","container":"container_xyz789"}]}]},{"role":"user","content":"continue"}]}|}
    in
    check "xp container string ann. -> anthropic native"
      (contains (xp_capture ())
         {|"container": "container_xyz789"|}
       && not (contains (xp_capture ()) "[Anthropic container:")
       && contains reply "ant hello");
    (* malformed shapes are never carried, never crash *)
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"container":{"skills":[{"type":"anthropic"}]},"messages":[{"role":"user","content":"hi"}]}|}
    in
    check "xp container bad skill -> not carried"
      (not (contains (a2c_capture ()) "[Anthropic container:")
       && contains reply "hello text");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":[{"type":"text","text":"hi","annotations":[{"type":"container","container":123}]}]}]}|}
    in
    check "xp container bad ann. -> not native"
      (not (contains (xp_capture ()) {|"container":|})
       && contains reply "ant hello");
    (* same-protocol Anthropic passthrough is verbatim *)
    let reply = post_messages "ant1" anthropic_container in
    check "xp container anthropic passthrough verbatim"
      (reply = anthropic_container);
    (* auto mode classifier billing: safeguards body field
       travels with the anthropic-beta header to an
       Anthropic upstream unchanged, safeguard_results
       returns undropped; a chat upstream gets no
       safeguards field (non-Claude server checks
       unsupported, unknown field could error) *)
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","safeguards":{"auto_mode":{"enabled":true,"probe":"sg1"}},"anthropic_beta":["beta-x"],"messages":[{"role":"user","content":"run ls"}]}|}
    in
    check "xp safeguards -> anthropic upstream unchanged"
      (contains (xp_capture ()) {|"safeguards"|}
       && contains (xp_capture ()) {|"probe": "sg1"|}
       && contains (xp_capture ()) {|"anthropic_beta"|});
    check "xp safeguard_results -> chat inbound undropped"
      (contains reply {|"safeguard_results"|}
       && contains reply {|"verdict"|}
       && contains reply {|"allow"|});
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"safeguards":{"auto_mode":{"enabled":true}},"messages":[{"role":"user","content":"run ls"}]}|}
    in
    check "xp safeguards not injected into chat upstream"
      (not (contains (a2c_capture ()) {|"safeguards"|})
       && contains reply "hello text");
    let reply =
      post_messages "ant1"
        {|{"model":"m1","max_tokens":64,"safeguards":{"auto_mode":{"enabled":true}},"messages":[{"role":"user","content":"run ls"}]}|}
    in
    check "xp safeguards anthropic passthrough verbatim"
      (contains reply {|"safeguards"|});
    (* prompt_cache_key forwarding: OpenAI Chat Completions
       and Responses both carry a top-level string
       prompt_cache_key (cache-affinity routing hint);
       Anthropic Messages and Gemini have no such top-level
       field. The canonical request carries a non-empty
       string verbatim, chat/responses upstreams emit it
       natively, anthropic/gemini upstreams get no invented
       field and no visible text (it is a routing hint, not
       content), a tolerated prompt_cache_key on an
       anthropic inbound wire still comes out on
       chat/responses, and a non-string/empty value is
       never carried *)
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","prompt_cache_key":"pck-chat-1","messages":[{"role":"user","content":"hi"}]}|}
    in
    check "xp prompt_cache_key chat -> responses"
      (contains (xp_capture ())
         {|"prompt_cache_key": "pck-chat-1"|}
       && contains reply "resp hello");
    let reply =
      post_path "a2c1" "/v1/responses"
        {|{"model":"m1","prompt_cache_key":"pck-resp-1","input":"hi"}|}
    in
    check "xp prompt_cache_key responses -> chat"
      (contains (a2c_capture ())
         {|"prompt_cache_key": "pck-resp-1"|}
       && contains reply "hello text");
    let reply =
      post_path "a2c1" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"prompt_cache_key":"pck-ant-1","messages":[{"role":"user","content":"hi"}]}|}
    in
    check "xp prompt_cache_key anthropic tolerated -> chat"
      (contains (a2c_capture ())
         {|"prompt_cache_key": "pck-ant-1"|}
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/messages"
        {|{"model":"m1","max_tokens":64,"prompt_cache_key":"pck-ant-2","messages":[{"role":"user","content":"hi"}]}|}
    in
    check "xp prompt_cache_key anthropic tolerated -> resp"
      (contains (xp_capture ())
         {|"prompt_cache_key": "pck-ant-2"|}
       && contains reply "resp hello");
    let reply =
      post_path "xpant1" "/v1/chat/completions"
        {|{"model":"m1","prompt_cache_key":"pck-noant","messages":[{"role":"user","content":"hi"}]}|}
    in
    check "xp prompt_cache_key not to anthropic upstream"
      (not (contains (xp_capture ()) "prompt_cache_key")
       && not (contains (xp_capture ()) "pck-noant")
       && contains reply "ant hello");
    let reply =
      post_path "xpgem1" "/v1/responses"
        {|{"model":"m1","prompt_cache_key":"pck-nogem","input":"hi"}|}
    in
    check "xp prompt_cache_key not to gemini upstream"
      (not (contains (xp_capture ()) "prompt_cache_key")
       && not (contains (xp_capture ()) "pck-nogem")
       && contains reply "gem hello");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","stream":true,"prompt_cache_key":"pck-stream-1","messages":[{"role":"user","content":"hi"}]}|}
    in
    check "xp prompt_cache_key stream chat -> responses"
      (contains (xp_capture ())
         {|"prompt_cache_key": "pck-stream-1"|}
       && contains reply "[DONE]");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","prompt_cache_key":123,"messages":[{"role":"user","content":"hi"}]}|}
    in
    check "xp prompt_cache_key non-string not carried"
      (not (contains (xp_capture ()) "prompt_cache_key")
       && contains reply "resp hello");
    let reply =
      post_path "a2c1" "/v1/responses"
        {|{"model":"m1","prompt_cache_key":"","input":"hi"}|}
    in
    check "xp prompt_cache_key empty not carried"
      (not (contains (a2c_capture ()) "prompt_cache_key")
       && contains reply "hello text");
    let reply =
      post_path "xpchatresp" "/v1/chat/completions"
        {|{"model":"m1","messages":[{"role":"user","content":"hi"}]}|}
    in
    check "xp prompt_cache_key absent not invented"
      (not (contains (xp_capture ()) "prompt_cache_key")
       && contains reply "resp hello");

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
     check "health with token" (status = "200");
     (* /connect-set key: a stored credential replaces the
        gateway token on the wire (original precedence), so
        the gateway treats a non-token presented key as the
        explicit upstream key for that request only *)
     let reply =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             -H 'Authorization: Bearer sk-connect789' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/echo1/v1/chat/completions"
            (Filename.quote {|{"model":"m1","messages":[]}|})
            gateway_port)
     in
     check "connect key used upstream"
       (contains reply "Bearer sk-connect789");
     check "connect key not persisted"
       (not (contains (read_file store_path) "sk-connect789"));
     let status =
       curl
         (Printf.sprintf
            "-o /dev/null -w '%%{http_code}' -X POST \
             -H 'Content-Type: application/json' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/echo1/v1/chat/completions"
            (Filename.quote {|{"model":"m1","messages":[]}|})
            gateway_port)
     in
     check "no key still 401" (status = "401");
     (* cohere native /chat is a gateway route (opencode
        cohere provider posts baseURL + /chat) *)
     let reply =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             -H 'Authorization: Bearer sk-explicit' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/echo1/chat"
            (Filename.quote {|{"model":"m1","messages":[]}|})
            gateway_port)
     in
     check
       ("cohere /chat route forwarded: " ^ reply)
       (contains reply "\"/echo/chat\"");
     (* base without a version segment gains /v1 for chat
        endpoints, like fetch-models does: fetch succeeding
        while chat 404s was the claude-group failure *)
     ignore
       (run_capture
          (Printf.sprintf
             "python3 -c %s %s %d"
             (Filename.quote
                "import json,sys; p=sys.argv[1]; d=json.load(open(p)); d['providers'][0]['groups'].append({'id':'antv1','name':'antv1','kind':'text','status':'enabled','baseUrl':'http://127.0.0.1:'+sys.argv[2],'models':['m1'],'responseProtocol':'anthropic','authType':'inherit','credentialMode':'group','keys':['sk-ant']}); json.dump(d,open(p,'w'))")
             (Filename.quote store_path) upstream_port));
     let reply =
       curl
         (Printf.sprintf
            "-X POST -H 'Content-Type: application/json' \
             -H 'Authorization: Bearer sk-explicit' \
             --data-binary %s \
             http://127.0.0.1:%d/cxu/relay/antv1/messages"
            (Filename.quote {|{"model":"m1","messages":[]}|})
            gateway_port)
     in
     check
       ("anthropic base without /v1 gains it: " ^ reply)
       (contains reply "\"/v1/messages\""
       && contains reply "sk-explicit"
       && contains reply "2023-06-01");
     (* gemini native: opencode's google protocol appends
        /models/<model>:streamGenerateContent to the gateway
        baseURL; the gateway must canonicalize upstream to
        the web default /v1beta/models/{model}:... for a
        base with no version, a deepkey-style /v1 base, and
        the /v1beta/openai compat base, with dual
        x-goog-api-key + Bearer auth. The model lives in
        the path, not the body. *)
     ignore
       (run_capture
          (Printf.sprintf
             "python3 -c %s %s %d"
             (Filename.quote
                "import json,sys; p=sys.argv[1]; d=json.load(open(p)); [d['providers'][0]['groups'].append({'id':gid,'name':gid,'kind':'text','status':'enabled','baseUrl':'http://127.0.0.1:'+sys.argv[2]+suffix,'models':['gemini-x'],'responseProtocol':'gemini','authType':'inherit','credentialMode':'group','keys':['sk-gem']}) for gid,suffix in [('gemnv','/echo'),('gemv1','/echo/v1'),('gemcompat','/echo/v1beta/openai')]]; json.dump(d,open(p,'w'))")
             (Filename.quote store_path) upstream_port));
     List.iter
       (fun gid ->
         let reply =
           curl
             (Printf.sprintf
                "-X POST -H 'Content-Type: application/json' \
                 -H 'x-goog-api-key: sk-explicit' \
                 --data-binary %s \
                 'http://127.0.0.1:%d/cxu/relay/%s/models/gemini-x:streamGenerateContent?alt=sse'"
                (Filename.quote
                   {|{"contents":[{"role":"user","parts":[{"text":"hi"}]}]}|})
                gateway_port gid)
         in
         check
           ("gemini native upstream /v1beta path + dual auth ("
            ^ gid ^ "): " ^ reply)
           (contains reply
              "\"/echo/v1beta/models/gemini-x:streamGenerateContent?alt=sse\""
           && contains reply "Bearer sk-explicit"
           && contains reply "\"goog\": \"sk-explicit\""))
       [ "gemnv"; "gemv1"; "gemcompat" ]
   with error ->
     cleanup ();
     raise error);
  cleanup ();
  (* CLI store lock: a foreign POSIX lockf holder (the
     gateway accounting shape; flock(2) would not interact
     with OCaml Unix.lockf on Linux) blocks mutating CLI
     commands, does
     not block read-only ones, and releasing it lets the
     mutation through; a locked set+sync completes without
     self-deadlock. *)
  let holder = Filename.concat home "lock_holder.py" in
  let ready = Filename.concat home "lock-ready" in
  write_file holder
    (Printf.sprintf
       "import fcntl,time,sys\n\
        f=open(sys.argv[1],'a+')\n\
        fcntl.lockf(f,fcntl.LOCK_EX)\n\
        open(sys.argv[2],'w').write('ready')\n\
        time.sleep(30)\n");
  let holder_pid =
    spawn
      (Printf.sprintf "exec python3 %s %s %s"
         (Filename.quote holder)
         (Filename.quote (store_path ^ ".lock"))
         (Filename.quote ready))
  in
  wait_until (fun () -> Sys.file_exists ready);
  let run_timed args =
    run_capture
      (Printf.sprintf "timeout 2 env %s %s %s; echo exit:$?" env
         (Filename.quote cxu) args)
  in
  check "mutating CLI blocks on store lock"
    (contains (run_timed "stats-reset") "exit:124");
  let listed = run_timed "list" in
  check "read-only CLI ignores store lock"
    (contains listed "exit:0" && contains listed "relay");
  (try Unix.kill holder_pid Sys.sigkill with _ -> ());
  ignore (Unix.waitpid [] holder_pid);
  check "mutating CLI proceeds after lock release"
    (contains (run_timed "stats-reset") "exit:0");
  ignore
    (run_capture
       (Printf.sprintf
          "python3 -c %s %s"
          (Filename.quote
             "import json,sys; p=sys.argv[1]; d=json.load(open(p)); d['gateway']={'enabled':False}; json.dump(d,open(p,'w'))")
          (Filename.quote store_path)));
  let set_reply = run_timed "set relay remark=locktest" in
  check "locked set+sync completes"
    (contains set_reply "exit:0"
    && contains (read_file store_path) "locktest");
  (* relay edit propagation: provider.apiKey is mirrored
     into single-key group pools (quick create shape), the
     pool wins at dispatch, so editing apiKey must reach
     the pool; editing a mirrored pool back mirrors
     provider.apiKey *)
  let run_slow args =
    run_capture
      (Printf.sprintf "timeout 15 env %s %s %s; echo exit:$?" env
         (Filename.quote cxu) args)
  in
  let set_reply = run_slow "set relay apiKey=sk-edited999" in
  check
    ("edit apiKey propagates to mirrored pools: " ^ set_reply)
    (contains set_reply "exit:0"
    && contains (read_file store_path) "\"sk-edited999\""
    (* the good group pool was edited to multi-key earlier
       ([sk-test, sk-b]) and must stay untouched *)
    && contains (read_file store_path) "\"sk-b\"");
  let set_reply =
    run_slow "group-set relay main keys=sk-group777"
  in
  check "edit mirrored pool mirrors provider apiKey"
    (contains set_reply "exit:0"
    && contains (read_file store_path)
         "\"apiKey\": \"sk-group777\"");
  (* per-group independent settings: own key pool + baseUrl
     override on group-add, explicit provider inheritance,
     and fetch with no key anywhere names the missing step
     instead of surfacing a bare upstream 401 *)
  let add_reply =
    run_slow
      (Printf.sprintf
         "group-add relay ownkey keys=sk-ownkey1 \
          credentialMode=group \
          baseUrl=http://127.0.0.1:%d/good"
         upstream_port)
  in
  check
    ("group-add own key + baseUrl override: " ^ add_reply)
    (contains add_reply "exit:0"
    && contains (read_file store_path) "\"sk-ownkey1\"");
  let add_reply =
    run_slow "group-add relay inheritgrp credentialMode=provider"
  in
  check
    ("group-add explicit inherit: " ^ add_reply)
    (contains add_reply "exit:0"
    && contains (read_file store_path) "\"inheritgrp\"");
  ignore
    (run_capture
       (Printf.sprintf
          "python3 -c %s %s %d"
          (Filename.quote
             "import json,sys; p=sys.argv[1]; d=json.load(open(p)); d['providers'].append({'id':'nokeyprov','name':'nokeyprov','baseUrl':'http://127.0.0.1:'+sys.argv[2]+'/good','apiKey':'','groups':[{'id':'default','name':'default','kind':'text','status':'enabled','models':[],'responseProtocol':'openai','authType':'inherit','credentialMode':'group','keys':[]}]}); json.dump(d,open(p,'w'))")
          (Filename.quote store_path) upstream_port));
  let fetch_reply = run_slow "fetch nokeyprov default 2>&1" in
  check
    ("fetch no key guides to add key: " ^ fetch_reply)
    (contains fetch_reply "no API key for this group");
  (* mistral/cohere are opencode-native protocols: group-add
     accepts them and sync maps to their @ai-sdk packages *)
  let add_reply =
    run_slow
      "group-add relay mistralgrp keys=sk-mistral \
       credentialMode=group responseProtocol=mistral models=m1"
  in
  check
    ("group-add mistral protocol: " ^ add_reply)
    (contains add_reply "exit:0");
  let add_reply =
    run_slow
      "group-add relay coheregrp keys=sk-cohere \
       credentialMode=group responseProtocol=cohere models=m1"
  in
  check
    ("group-add cohere protocol: " ^ add_reply)
    (contains add_reply "exit:0");
  ignore (run_slow "sync");
  let synced =
    read_file (Filename.concat config "opencode.json")
  in
  check "sync mistral npm" (contains synced "@ai-sdk/mistral");
  check "sync cohere npm" (contains synced "@ai-sdk/cohere");
  print_endline "test_cxugateway ok"
