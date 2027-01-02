# ococ Rattle 重构

2027-01-02 11:26 用户主会话亲令：OCaml 分支暂停（已推送核验
cat-sla-xiaohuoji 本地 ef63816/D1808、远端 a652e70d、tree 911ce04b），
用 Rattle + `.rti` 预编译 std 重构目前工作然后继续。

## 口径

- OCaml 版 `~/workspace/ococ-sla/cat-sla` 为参照与差分 oracle，
  OCaml 分支冻结、不再续 D 面，slice_a/b/c 原样保留。
- 累计仍 120 分；D96–D1808 为 WIP 未计分，待 muse 复跑/合并/计分，
  本重构不改变该口径，不把推送或移植说成计分生效。
- 移植逐模块进行：每片与 OCaml 原版同输入差分、逐字节比对，
  结果落 `~/workspace/ococ-sla/evidence/`。
- 不改 cat-sla OCaml 树；推送与中继报告由父代理/muse 口径决定。

## 工具链（教程 ~/workspace/user/files/rattle-tutorial.md）

- 编译器：`~/workspace/local-tools/rattle-3237c1496/rattle`
  （Abreto 预编译 build-3237c1496，notices/ 同目录，
  SHA-256 f33002fbf311d44a0c1d4df229dbcbed5bdb06e401a992fb12f615fdc35747e0）
- std 源码：`~/workspace/rattle-src/rattle/library/`
  （anthropics/rattle 同 commit 3237c1496bb7566637d2bacf51c67d8c984d4e56）
- std 预编译产物：`~/workspace/local-tools/rattle-stdlib-prebuilt/`
  （七 crate × .rti/.rtc/.rtg/.rts 共 28 件，build_stdlib.sh 可重跑）
- 日常编译一律传预编译 `.rti`（见 build.sh），不传 std 源码根。

## 构建与差分

```bash
./build.sh bench bench.rt bench_rt && ./bench_rt   # 9227465 299999995
./build.sh ococ_rattle src/main.rt ococ_rattle
diff/run_diff.sh                                    # OCaml oracle vs Rattle
./build.sh ococ_rattle2 src/main2.rt ococ_rattle2
diff2/run_diff2.sh                                  # slice 2 差分
./build.sh ococ_rattle3 src/main3.rt ococ_rattle3
diff3/run_diff3.sh                                  # slice 3 差分
./build.sh ococ_rattle4 src/main4.rt ococ_rattle4
diff4/run_diff4.sh                                  # slice 4 差分
./build.sh ococ_rattle5 src/main5.rt ococ_rattle5
diff5/run_diff5.sh                                  # slice 5 差分
./build.sh ococ_rattle6 src/main6.rt ococ_rattle6
diff6/run_diff6.sh                                  # slice 6 差分
./build.sh ococ_rattle7 src/main7.rt ococ_rattle7
diff7/run_diff7.sh                                  # slice 7 差分
./build.sh ococ_rattle8 src/main8.rt ococ_rattle8
diff8/run_diff8.sh                                  # slice 8 差分
./build.sh ococ_rattle9 src/main9.rt ococ_rattle9
diff9/run_diff9.sh                                  # slice 9 差分
./build.sh ococ_rattle10 src/main10.rt ococ_rattle10
diff10/run_diff10.sh                                # slice 10 差分
./build.sh ococ_rattle11 src/main11.rt ococ_rattle11
diff11/run_diff11.sh                                # slice 11 差分
./build.sh ococ_rattle12 src/main12.rt ococ_rattle12
diff12/run_diff12.sh                                # slice 12 差分
./build.sh ococ_rattle13 src/main13.rt ococ_rattle13
diff13/run_diff13.sh                                # slice 13 差分
```

## 已移植

- `src/tool_model_policy.rt` ← `lib/tool_model_policy.ml`（40 行，
  纯函数、无 IO、无外部依赖）：uses_patch / model_tools。
  差分 56 例（14 模型 × websearch × full_codemode）逐字节一致，
  见 diff/oracle.out 与 diff/rattle.out（md5 相同）。
- slice 2（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice2_1131/summary.txt`，
  差分驱动 src/main2.rt + diff2/run_diff2.sh，共 2402 行逐字节
  一致，md5 9171745f09f2bc7ea970e429dcdeb2fe）：
  - `src/session_environment.rt` ← `lib/session_environment.ml`
    （20 行）：get/set/clear 快照语义，Hashtbl 改关联 Vec；
    OCaml 进程全局实例未移植（调用方持有值）。13 例。
  - `src/network_guard.rt` ← `lib/network_guard.ml`（51 行）：
    hostname_of_url / is_loopback_url / refuse_network，
    字节串 Vec<u8>。42 URL + 5 refuse 例。
  - `src/pty_protocol.rt` ← `lib/pty_protocol.ml`（67 行）：
    meta_frame / chunks / valid_utf8 / decode_input，Vec<u8>。
    6 + 8 + 34 例。
  - `src/unicode_norm.rt` ← `lib/unicode_norm.ml`（57 行，
    表格 53,944 B）：decompose / combining_class，表格由
    diff2/gen_unicode.py 从 oracle 字面量生成（分解 2061 条、
    combining class 922 条），勿手改。20 样本 + 12 class +
    0..70000 穷举（非平凡 2250 条）。

- slice 3（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice3_1134/summary.txt`，
  差分驱动 src/main3.rt + diff3/run_diff3.sh，共 693 行逐字节
  一致，md5 a233331155cdd08b92880f1863a6ac7b；slice 1/2 回归
  仍零 diff）：
  - `src/json.rt` ← `lib/json.ml` 值子集：t（Number 保源文本）、
    find（首匹配）、as_string/as_bool/as_array/as_object、
    as_float/as_int、equal（Number 按 float 比、解析失败按
    原字节）、紧凑 to_string/escape_into。float_of_string_opt
    语法按 oracle 探针钉住（下划线任意位置、十六进制浮点、
    inf/infinity/nan 大小写与符号、溢出 inf/下溢带符号零）；
    十六进制宽尾数 f64 累加可能二次舍入（JSON 数字永不
    十六进制，解析后路径精确）。JSONC 解析器、pretty 打印、
    error 表面见 slice 4。
  - `src/message_value.rt` ← `lib/message.ml` 的 json 类型 +
    `lib/message_json.ml` 的 json_to_string/escape_string：
    Float 整数值 |f|<1e15 走 %.1f、其余 %.17g（17 位有效
    数字经 {:.16e} 重构 %g 版式，inf/nan/-nan 已钉）；Int 为
    i64（OCaml 63 位范围内）。Message 其余记录与
    Message_json 编解码见 slice 5。
  - `src/model_ref.rt` ← `lib/model_ref.ml`：parse/to_string/
    equal/parse_model。
  - `src/error_summary.rt` ← `lib/error_summary.ml`（75 行）：
    cause 链用 arena 索引保 memq 物理同一语义（自环/双环
    终止、8 条上限、tag>name>unknown、空 message 丢弃）。
  - `src/verbosity.rt` ← `lib/verbosity.ml`（101 行）：
    openai_model_id/supports_verbosity/default，gpt-6 先于
    -chat/-image 检查的顺序已钉。
  - `src/codemode_inventory.rt` ← `lib/codemode_inventory.ml`
    （62 行）：overrides/idempotent/adapt/inventory_tools，
    durable 胜 idempotent、重复键首匹配。
  - `src/provider_options_v1.rt` ← `lib/provider_options_v1.ml`
    （72 行）：provider/model/compatible_model，顺序与重复键
    保真、headers/body 首现查找。
  - `src/config_model.rt` ← `lib/config_model.ml`（52 行）：
    decode_short/decode，错误消息逐字节一致。

- slice 4（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice4_1135/summary.txt`，
  差分驱动 src/main4.rt + diff4/run_diff4.sh（同表由
  diff4/gen_drivers.py 生成），共 224 行逐字节一致，
  md5 ccd9505097a884e99bb925fb02821278；slice 1/2/3 回归
  仍零 diff）：
  - `src/json.rt` 补完 `lib/json.ml` 全模块（537 行）：
    JSONC 解析器 parse（注释/尾逗号/仅 offset 0 的 BOM、
    数字源文本保真、重复键首位末值、深度上限 512 且失败
    偏移在跳空白之前、\u 代理对合并/孤代理 U+FFFD/高代理
    后非低 \u 被吞仍只出 U+FFFD、错误 message/offset/
    line/column 逐字节）、to_string_pretty、error_to_string、
    syntax_error_string（Bun 文案启发式全分支：EOF/奇数
    未转义引号/Property name/Expected '}'/identifier）。
    164 例解析表（61 ok 全 roundtrip、103 err）+ 32 例
    syntax 直测 + pretty 直测 + 深度 100–600/对象深嵌 +
    生成例（1000 元数组、100 键重复去重、\u0000–\u00ff
    全表）。边界：parse_exn 以 panic 载同文案（消息含非
    UTF-8 原字节时 lossy）；dedup 全尺寸用小 fold（结果
    同 oracle，巨型对象 O(n²)）；oracle 大输入 Thread.yield
    为调度行为不复刻。

- slice 5（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice5_1137/summary.txt`，
  差分驱动 src/main5.rt + diff5/run_diff5.sh（同表由
  diff5/gen_drivers.py 生成），285 例共 587 行逐字节一致，
  md5 a3823c821a92a58d648194ab6bb763e4；slice 1–4 回归
  仍零 diff、md5 不变）：
  - `src/message.rt` ← `lib/message.ml`（611 行）记录类型
    全集（Message 十一变体、AssistantContent、ToolState/
    ToolContent、CompactionStatus、snapshot/retry、tokens、
    error、location/shell 记录）+ 纯 helper（type_name、
    base_of、content_visibly_empty、error_of_message、
    normalize_error、parse_model_ref、text_of、llm_user_text、
    truncate_title）。未移植：Identifier/create_id/
    create_session_id/now_ms 与盖时间戳的构造器、
    fail_unsettled_tools（IO/随机/时钟）。
  - `src/message_json.rt` ← `lib/message_json.ml`（1164 行）
    全模块：to_json/of_json 全变体编解码、子记录 codec、
    to_string、json_of_string/of_string 手写解析器。
    语义经 oracle 探针钉住：重复键首匹配、额外字段忽略、
    可选字段 null 为类型错（compaction part 的
    id/encrypted/text 与 running data 例外、任意形读）、
    列表解码最右坏项先报（fold_right）、of_json 先验
    type 再验 base（msg_ 前缀）后验变体体、编码字段序
    逐字（user/synthetic 的 type 末位、compaction failed
    为 tokens/cost/error、compaction part encrypted 胜
    text 且皆无出 text:null）、as_int 的 int_of_float
    63 位回绕与 as_int64 的 Int64.of_float 越界 i64::MIN、
    解析器数字 token 贪婪集与 int→float 回退、\u 不配
    代理对（CESU 字节）且下划线可入十六进制、裸控制
    字节可入串。83 例 msg_ok 往返全保真，140 例
    msg_err、62 例 json_err 错误形逐字节。

- slice 6（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice6_1140/summary.txt`，
  差分驱动 src/main6.rt + diff6/run_diff6.sh（同表由
  diff6/gen_drivers.py 生成），4184 行中 4183 行逐字节
  一致，唯一差异为 1 ulp libm exp 差（见下）；slice 1–5
  回归仍零 diff、md5 不变）：
  - `src/fuzzy.rt` ← `lib/fuzzy.ml`（693 行）全模块：
    fuzzysort go（泛型 target + FnMut keys/score_fn、
    threshold/limit 显式）/single_score、locale_compare/
    locale_compare_base，及 codepoints/lowercase_cp/
    encode_cp/remove_accents/trim_js/split_js_whitespace/
    normalize/denormalize。UTF-16 单位比对、accents 折叠
    后小写（İ 先折 I）、JS 空白 trim/split、spaces 词
    去重与逆序扣分、heap tie 原序（fastpriorityqueue）
    均经 oracle 探针钉住。依赖子集：`src/fuzzy_accents.rt`
    表 611 条由 diff6/gen_accents.py 生成（勿手改）；
    Tui_util 只转写 decode（无效字节 U+FFFD 逐字节）。
    浮点 pow 用 powf_almost_nearest；normalize(-20003)
    与 glibc exp 差 1 ulp（Rattle 为正确舍入，mpmath
    已证），扫掠差率约 0.1%，排序/tie 不受影响。

- slice 7（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice7_1143/summary.txt`，
  差分驱动 src/main7.rt + diff7/run_diff7.sh（同表由
  diff7/gen_drivers.py 生成），共 2803 行逐字节一致，
  md5 7647b11aff687120d83763e6da5fa374；slice 1–5 回归
  仍零 diff、md5 不变，slice 6 仍 4183/4184 已知
  1 ulp libm exp 差不变）：
  - `src/session_usage.rt` ← `lib/session_usage.ml`
    （185 行）全模块：visible_output_tokens/tokens/
    cache_ttl/calculate_cost/round_half_up/
    context_sized_tokens/record/add。OCaml max/min 的
    nan/-0 语义、Float.compare nan 最小、tier 严格
    context>size 且最大 size 胜、等 size 稳定首选、
    provider 报价权威（零/负/nan 皆然）、cache_ttl
    1h>5m 与 30m>12h、details 非对象不回退 prompt
    均经 oracle 探针钉住。
  - `src/location.rt` ← `lib/location.ml`（47 行）
    全模块：类型 + bind + resolve_remote。resolve 与
    is_dir 均为注入闭包（Project.resolve 未移植；
    is_dir 的 Unix.stat IO 由宿主按原契约提供：
    stat 跟随符号链接、任何错误为 false）；bind
    短路与 oracle 一致，差分驱动以毒丸闭包钉住
    is_dir 只在 workspace_id=None 且 host_available
    时被咨询。
  - `src/server_auth.rt` ← `lib/server_auth.ml`
    （140 行）全模块 + `src/sha256.rt` ←
    `lib/provider_bedrock.ml` 的 sha256_raw/
    hex_of_raw/sha256_hex/hmac_sha256 子集（原
    47–186 行）。session/file-ticket 签发与校验、
    base64url、ct_equal/equal_secret、authorized。
    Unix 时钟注入：now_ms 显式参数（OCaml 可选参数
    默认墙钟不移植）；stamp 解析拒 >max_int 且不
    调用 MAC 闭包、空 MAC 永不通过、63 位回绕
    （max_int ticket stamp 的 expires*1000 回绕为负
    永不通过、issue 于 now_ms=max_int 返回回绕
    expiry）均已钉。

- slice 8（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice8_1150/summary.txt`，
  差分驱动 src/main8.rt + diff8/run_diff8.sh（同表由
  diff8/gen_drivers.py 生成），共 3675 行逐字节一致，
  md5 7e78a2bc8c81c7d24a03b04e3d603789；slice 1–5、7
  回归仍零 diff、md5 不变，slice 6 仍 4183/4184 已知
  1 ulp libm exp 差不变）：
  - `src/tool_updates.rt` ← `lib/tool_updates.ml`
    （91 行）全模块：define/namespace/entry_name/
    fold_tools/flatten_tools/tool_names/withdrawn_tools。
    removals 先行、addition 同名原地替换、重复 addition
    后者胜且取后者序位、flatten 重复后者胜保首位、
    空命名空间段拼出前导下划线均已钉。
  - `src/event_logger.rt` ← `lib/event_logger.ml`
    （48 行）全模块：event_types/is_logged/log_entry/
    Bus listen/unsubscribe/publish/attach。退订按物理
    同一移除全部副本（探针钉住），Rattle 以宿主分配的
    identity token 复刻 == 语义；listener 类型擦除
    Box<dyn FnMut + Drop>。
  - `src/completions.rt` ← `lib/completions.ml`
    （87 行，脚本表约 145KB）全模块：shells/normalize/
    invalid_message（OCaml %S 转义逐字节，含 0–255
    全字节探针）/missing_message/script 四脚本。
    脚本表由 diff8/gen_tables.py 从 oracle 转储生成
    （勿手改），差分含四脚本全 hex 逐字节。
  - `src/provider_env.rt` ← `lib/provider_env.ml`
    （104 行）全模块：24 provider env 表（脚本从
    oracle 解析生成）/env_names/credential_env_names/
    lookup/present_names（getenv 注入，调用次数与
    短路已钉）/configured_model。裸 Sys.getenv_opt
    绑定不移植，宿主注入。
  - `src/web_shell_snapshot.rt` ←
    `lib/web_shell_snapshot.ml`（47 行）全模块：
    raw_length + gzip_base64 3448 字符表（生成，
    勿手改），差分全 hex。
  - `src/push_crypto.rt` ← `lib/push_crypto.ml`
    （149 行）全模块：context/hkdf_sha256（RFC 5869
    向量，>255*32 panic 对 oracle Char.chr 抛错）/
    p256_spki/spki_point/agree/seal/open_sealed。
    EC（openssl CLI）、base64、AES-256-GCM、随机
    均为注入闭包并注明契约；差分 oracle 侧用
    diff8/machine_link.ml 确定性替身、Rattle 侧注入
    逐字节相同假实现，协议分支（canonical base64、
    点形、SPKI 前缀/长度、derive 长度、seal/open
    框架与篡改拒绝）全覆盖。真实 openssl/AES
    实现本身未移植，待宿主按契约提供。

- slice 9（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice9_1153/summary.txt`，
  差分驱动 src/main9.rt + diff9/run_diff9.sh（同表由
  diff9/gen_drivers.py 生成），共 515 行逐字节一致，
  md5 9d71a3c130a9bcc51ec5634a450eff55；slice 1–5、7、8
  回归仍零 diff、md5 不变，slice 6 仍 4183/4184 已知
  1 ulp libm exp 差不变）：
  - `src/app.rt` ← `lib/app.ml`（16 行）全模块：
    Info/make 默认/useragent。
  - `src/pty_info.rt` ← `lib/pty_info.ml`（57 行）全模块：
    Info 解码（pty 前缀、status、pid/exitCode 非负整数、
    重复键首匹配、两档错误文案）。
  - `src/session_view.rt` ← `lib/session_view.ml`（85 行）
    全模块：水位语义 + apply_view/apply_execution 作用于
    SessionFields 字段子集；同毫秒 idle+1、shutdown 不动、
    i64::MAX +1 回绕已钉。
  - `src/tool_wire.rt` ← `lib/tool_wire.ml`（33 行，11 工具
    静态表）全模块：表由 diff9/gen_tables.py 从 oracle
    转储生成（勿手改），websearch 年份为 overrides(year)
    注入。
  - `src/which_util.rt` ← `lib/which_util.ml`（48 行）
    全模块：PATH/Path 搜索 + bin 追加；is_executable/
    sys_getenv 注入；env 无 PATH/Path 仍回退 Sys 的
    oracle quirk 保真。另 `src/filename_util.rt` 为
    OCaml Filename.concat/dirname 子集。
  - `src/logging.rt` ← `lib/logging.ml`（158 行）格式化/
    环形缓冲子集：file 渠道消毒、level、format_lines、
    Logger 200 条环形 + sink/stderr 注入、trim 常量/
    trim_due。trim 文件压缩 IO 未移植。
  - `src/kv.rt` ← `lib/kv.ml`（191 行）全模块含
    Leader_lease：prefix_end（无效 UTF-8 算术折叠、截断
    panic 对 oracle 抛错）、get/set/remove/scan/scan_all
    （limit NaN/>=2^62 clamp 语义已钉）、SQL 文本逐字节；
    Sqlite_store 以 Store 四闭包注入（exec/query/now_ms/
    sql_text）。
  - `src/model_preference.rt` ← `lib/model_preference.ml`
    （146 行）全模块：decode/encode/resolve/recent/
    favorite + load/save/save_variant/add_recent/
    set_favorite/toggle_favorite；文件 IO 注入
    （read_file/write_file，write 契约 mkdir 一层+tmp+
    rename+吞错），file_path 取 state_dir 参数。

- slice 10（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice10_1159/summary.txt`，
  差分驱动 src/main10.rt + diff10/run_diff10.sh（同表由
  diff10/gen_drivers.py 生成），共 305 行逐字节一致，
  md5 9012627237ba7ebdfc66675c3af1c874；slice 1–5、7–9
  回归仍零 diff、md5 不变，slice 6 仍 4183/4184 已知
  1 ulp libm exp 差不变）。累计 41 移植单元：
  - `src/global_paths.rt` ← `lib/global_paths.ml`（164 行）
    全模块：of_env/entries/names/get/resolve_path/
    database_path/ensure_directories/ensure_dirs；env/
    passwd_home/cwd/exists/mkdir 注入（mkdir 分
    EEXIST/Other），current 不移植。OPENCODE_TEST_HOME
    空保留、OPENCODE_DB 空 resolve 到 data 已钉。
  - `src/handoff_signal.rt` ← `lib/handoff_signal.ml`
    （33 行）全模块：时钟注入，63 位回绕。
  - `src/bun_path.rt` ← `lib/bun_path.ml`（57 行）全模块：
    access/getenv/sys_path 注入；目录 X_OK 命中、显式空
    path 只查 common 已钉。
  - `src/fs_util.rt` ← `lib/fs_util.ml`（69 行）全模块：
    recoverable/resolve/read_file_string_safe/exists_safe/
    is_dir/is_file，fatal 以 Err 载 oracle Failure 文案。
  - `src/npm_config.rt` ← `lib/npm_config.ml`（83 行）
    全模块：camel/parse_value/load/registry，read_file
    注入（open 失败出 {}、读错传播，目录 .npmrc 已钉）。
  - `src/command_service.rt` ← `lib/command_service.ml`
    （76 行）全模块：同名原地替换、逃逸 editor、execute
    重入（换出回调调用）。
  - `src/provider_gateway.rt` ← `lib/provider_gateway.ml`
    （14 行）全模块 + `src/provider_plugins.rt`
    gateway_url 子集 + `src/shared_cache.rt` fingerprint
    子集（sha256 用 slice 7 端口）。
  - `src/location_watcher_policy.rt` ←
    `lib/location_watcher_policy.ml`（58 行）全模块 +
    `src/plugin_transform_state.rt` ←
    `lib/plugin_transform.ml` State 子集（create/get/
    transform/reload/revision/batch/shutdown/changes；
    group 机器未移植）。notify 逐 listener 读最新、
    snapshot 迭代、batch 合并、shutdown 冻结、raising
    transform 留 dirty、batch 错误优先序均已钉；oracle
    异常走 Result Err 通道（Rattle panic=abort，
    catch_unwind 无效），editor 类型擦除 Rc<dyn Any>。

- slice 11（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice11_1202/summary.txt`，
  差分驱动 src/main11.rt + diff11/run_diff11.sh（同表由
  diff11/gen_drivers.py 生成），共 213 行逐字节一致，
  md5 8d5ae50e2d160c8c86cc8e900119cd56；slice 1–5、7–10
  回归仍零 diff、md5 不变，slice 6 仍 4183/4184 已知
  1 ulp libm exp 差不变）。累计 46 移植单元：
  - `src/git_executable.rt` ← `lib/git_executable.ml`
    （97 行）全模块：posix normalize/join、host_resolve、
    darwin_developer_dirs、resolve/git_executable。
    cwd/getenv/read_link/exists 注入，default_dirs 惰性；
    explicit developer_dir 不 trim（env 才 trim）、
    shim 候选跳过不咨询 exists、仅 win32/darwin 咨询
    which 均已钉。
  - `src/instruction_builtins.rt` ←
    `lib/instruction_builtins.ml`（119 行）全模块：
    environment 三盒、date_string（宿主 localtime 分解
    注入）、load/render_initial/render_update（previous
    重复键首匹配）。
  - `src/ai_request_transport.rt` ←
    `lib/ai_request_transport.ml`（106 行）全模块 +
    `src/ai_core.rt` endpoint 子集（oracle 867–965 行）：
    header 大小写不敏感 merge、query 大小写敏感、
    apply_query 首现位替换/全空 values 留尾 ?、
    api_with 缺字段保旧、thunk 只在 resolve 读、
    embedding_chunks 空输入 [[]] 与 [] 之别已钉。
  - `src/shell_cleanup.rt` ← `lib/shell_cleanup.ml`
    （101 行）全模块：output pattern、7 天保留 sweep、
    running 文件保留（同 path 首条目胜）、stale/gone
    terminate 序；readdir/stat/unlink/exists/terminate
    注入，真实 FS fixture 差分。
  - `src/config_discovery.rt` ← `lib/config_discovery.ml`
    （163 行）全模块 + filename_util basename 子集：
    normalize/directories_up/dedup/discover/global_files；
    cwd/realpath/exists/is_dir 注入，global 开等值隐藏、
    关前缀隐藏、start 为 config 目录（含 symlink）只查
    一层均已钉。

- slice 12（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice12_1205/summary.txt`，
  差分驱动 src/main12.rt + diff12/run_diff12.sh，共 115 行
  逐字节一致，md5 7d70e40b2c254a3016d19590ea47cabf；
  slice 1–5、7–11 回归仍零 diff、md5 不变，slice 6 仍
  4183/4184 已知 1 ulp libm exp 差不变）。累计 51 移植单元：
  - `src/private_executable.rt` ← `lib/private_executable.ml`
    （120 行）全模块：install/write/validate/private_directory。
    FS/clock/pid 注入（Host 闭包束，异常保 Failure/Unix/Sys
    三形走 Err）；mkdir_p 祖先全 0700、symlink/file root
    Unsafe、corrupt cache 无 replace 失败有 replace 重写、
    dest 为目录 replace 仍 Unsafe、win32 .exe、sha 截
    min(16,len) 均已钉。oracle 真实 FS fixture，Rattle
    假 FS 镜像；other-user 分支本机无法 chown 未差分。
  - `src/file_mutation.rt` ← `lib/file_mutation.ml`（80 行）
    全模块：key_of 词法规范化 + 排序多路锁、owner 重入
    计数。oracle 阻塞 Mutex 改虚拟线程 step 机（caller
    持表、显式 tid，FIFO 队列为 oracle 未定序的调度纪律）；
    顺序取得、阻塞时已取得者保持（partial hold）已钉。
  - `src/keyed_mutex.rt` ← `lib/keyed_mutex.ml`（115 行）
    全模块：FIFO 队列、users 计数删条、cancel_waiter。
    同上虚拟线程 step 机，key 为字节串；owner 重 acquire
    立即返回但留 stale queue head/users 的 quirk 保真。
  - `src/live_overlay.rt` ← `lib/live_overlay.ml`（127 行）
    全模块：Live_text（append 无 set 为 no-op、替换最后
    Text part）+ Live_tool_metadata（merge 首现序/overlay
    胜、仅 Running part、clear call 空表删条）。进程全局
    Hashtbl 改 caller 持状态值。
  - `src/config_watch.rt` ← `lib/config_watch.ml`（130 行）
    全模块：plan/contains/inputs。目录 watch 不覆盖目录
    自身（父级 entry 仍 watch）、重复 parent 首现序、
    names 排序去重、相同 target 首位折叠、inputs 大小写
    不敏感且覆盖 root + root/names 均已钉；cwd 注入。

- slice 13（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice13_1208/summary.txt`，
  差分驱动 src/main13.rt + diff13/run_diff13.sh，共 119 行
  逐字节一致，md5 a96cf1b903545dff8031160c6242d3ec；
  slice 1–5、7–12 回归仍零 diff、md5 不变，slice 6 仍
  4183/4184 已知 1 ulp libm exp 差不变）。累计 55 移植单元
  （54 全模块 + message_value 子集）：
  - `src/state_group.rt` ← `lib/state_group.ml`（135 行）
    全模块：domain/group/transform_plain/transform_grouped/
    reload/reload_grouped/batch/notify_batched。分组失败
    全组 detach（逆注册序）、failure 只报一次且 message 为
    Printexc 形 Failure(%S)、refresh 按域名去重首 notifier
    胜、disabled 组忽略后续注册、notify 失败不 disable、
    report 抛错在 detach 后传播、batch 重复保留 FIFO flush、
    body 错留 pending、flush 错丢余项均已钉；异常走 Err
    载 Failure payload。
  - `src/session_execution.rt` ← `lib/session_execution.ml`
    （120 行）全模块：begin/finish/is_active/active/
    interrupt/is_interrupted/is_owner/claim_drain +
    deleted/settle hooks。进程全局改 caller 持状态、显式
    tid、await_idle 改 step 机；begin 后 claim 为 Adopted
    且不清 interrupted、Owned/begin 才清、hooks 序与吞错
    均已钉；active 为插入序（oracle Hashtbl fold 序未定）。
  - `src/plugin_ocaml.rt` ← `lib/plugin_ocaml.ml`（90 行）
    全模块：has_js_extension（ASCII 大小写不敏感）/
    classify（js > .ml 大小写敏感 > 可执行）/三档错误文案
    逐字节/resolve_entry/server/tui。is_executable_file
    注入（stat S_REG + access X_OK、错为 false）。
  - `src/shared_cache.rt` ← `lib/shared_cache.ml`（198 行）
    全模块（fingerprint 子集补完）：transient 分类表、
    VirtualClock、get_async/get/poll/join_step。虚拟时钟 +
    虚拟线程 step 机（step/run_due）；fresh 边界
    now-time<interval、force、failure 存储 fresh、keep 保
    last good、Die/Interrupt 不存储且旧值保原时刻、transient
    重试 1s/2s/4s 共 3 次、join 同 handle、unread 淘汰
    （>24h、loading 不淘汰、unread 延至 2*interval）均已钉；
    real_clock 不移植，宿主供时。
