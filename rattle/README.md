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
./build.sh ococ_rattle14 src/main14.rt ococ_rattle14
diff14/run_diff14.sh                                # slice 14 差分
./build.sh ococ_rattle15 src/main15.rt ococ_rattle15
diff15/run_diff15.sh                                # slice 15 差分
./build.sh ococ_rattle16 src/main16.rt ococ_rattle16
diff16/run_diff16.sh                                # slice 16 差分
./build.sh ococ_rattle17 src/main17.rt ococ_rattle17
diff17/run_diff17.sh                                # slice 17 差分
./build.sh ococ_rattle18 src/main18.rt ococ_rattle18
diff18/run_diff18.sh                                # slice 18 差分
./build.sh ococ_rattle19 src/main19.rt ococ_rattle19
diff19/run_diff19.sh                                # slice 19 差分
./build.sh ococ_rattle20 src/main20.rt ococ_rattle20
diff20/run_diff20.sh                                # slice 20 差分
./build.sh ococ_rattle21 src/main21.rt ococ_rattle21
diff21/run_diff21.sh                                # slice 21 差分
./build.sh ococ_rattle22 src/main22.rt ococ_rattle22
diff22/run_diff22.sh                                # slice 22 差分
./build.sh ococ_rattle23 src/main23.rt ococ_rattle23
diff23/run_diff23.sh                                # slice 23 差分
./build.sh ococ_rattle24 src/main24.rt ococ_rattle24
diff24/run_diff24.sh                                # slice 24 差分
./build.sh ococ_rattle25 src/main25.rt ococ_rattle25
diff25/run_diff25.sh                                # slice 25 差分
./build.sh ococ_rattle26 src/main26.rt ococ_rattle26
diff26/run_diff26.sh                                # slice 26 差分
./build.sh ococ_rattle27 src/main27.rt ococ_rattle27
diff27/run_diff27.sh                                # slice 27 差分
./build.sh ococ_rattle28 src/main28.rt ococ_rattle28
diff28/run_diff28.sh                                # slice 28 差分
./build.sh ococ_rattle29 src/main29.rt ococ_rattle29
diff29/run_diff29.sh                                # slice 29 差分
./build.sh ococ_rattle30 src/main30.rt ococ_rattle30
diff30/run_diff30.sh                                # slice 30 差分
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

- slice 14（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice14_1211/summary.txt`，
  差分驱动 src/main14.rt + diff14/run_diff14.sh，共 2757 行
  逐字节一致，md5 d3363526f3fd23da3ddc556bbbbdbb27；
  slice 1–5、7–13 回归仍零 diff、md5 不变，slice 6 仍
  4183/4184 已知 1 ulp libm exp 差不变）。累计 59 移植单元
  （58 全模块 + message_value 子集）：
  - `src/ai_job_outcomes.rt` ← `lib/ai_job_outcomes.ml`
    （183 行）全模块：state/failure/status/result_failure/
    unfinished_message + xAI/MiniMax/queued-image/AssemblyAI
    四协议表。未知状态 Invalid_output（%S 转义逐字节）、
    表映射到未知值走无引号文案、MiniMax task 非对象不回退
    body、error.code 数字保源文本（1002.0 不命中）、重复键
    首匹配（直接构造）与解析去重末值均已钉。
  - `src/drive_manifest.rt` ← `lib/drive_manifest.ml`
    （179 行）全模块：valid_name/valid_endpoint/decode/
    resolve。端口规范十进制且 ≤63 位 max_int（0x/下划线/
    前导零/符号全拒）、viewport 数字源文本整数（80.0/8e1
    拒）、viewport 错优先于 timeline、resolve getenv 注入
    且 HOME 先于 XDG_STATE_HOME 咨询（labelled default 先
    求值）、read/exists 注入分 read/not-found/decode 三形。
  - `src/oauth_page.rt` ← `lib/oauth_page.ml`（192 行）
    全模块 + `src/oauth_page_tables.rt`（diff14/gen_oauth.py
    从 oracle 转储生成，勿手改）：escape_html/render_card/
    render_document/success/error/cancelled/script_string/
    bootstrap。status/message/body/script 原样插入、
    headline/footnote/title/provider 转义、detail 仅
    空格/制表/换行/回车 trim（垂直制表保留）、模板单趟
    组装不重扫 marker 均已钉，页面全 hex 差分。
  - `src/websocket.rt` ← `lib/websocket.ml`（182 行）
    全模块 + `src/sha1.rt` ← `lib/project_id.ml`
    sha1_hex 子集（7–74 行）：accept_key/handshake/
    base64/hex_to_bytes/encode_frame/close_frame/
    close_code/feed 增量解析。64MiB 边界（等于等待、
    +1 报错）、63 位长度回绕负数报错、unmasked 先于
    长度检查、协议错 pending 原样保留且同 chunk 已完成
    帧丢失、RSV 位忽略、Other(200) 字节保真均已钉；
    Char.chr 越界（Other>255/负、close code 越界）走
    Err 载 Invalid_argument("Char.chr")。


- slice 15（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice15_1212/summary.txt`，
  差分驱动 src/main15.rt + diff15/run_diff15.sh（真实 FS
  fixture /tmp/xhj_rattle15_fix 双侧共用，oracle putenv、
  Rattle 假 env；Shell_select external uname_field 以
  diff15/uname_stub.c 钉 Linux），共 169 行逐字节一致，
  md5 115578eb793cb1409b76d5e62172edaa；slice 1–5、7–14
  回归仍零 diff、md5 不变，slice 6 仍 4183/4184 已知
  1 ulp libm exp 差不变）。累计 63 移植单元
  （62 全模块 + message_value 子集）：
  - `src/x25519.rt` ← `lib/x25519.ml`（227 行）全模块：
    RFC 7748 ladder、base_point/derive_public_key；
    非 32 字节走 Err 载 Invalid_argument 文案（scalar
    先于 u-coordinate、private key 先行已钉），差分含
    RFC 向量、零/小阶 u、顶位置位、p-1/p 形 u 与
    12 组生成例 DH 对称。
  - `src/project_id.rt` ← `lib/project_id.ml`（258 行）
    全模块补完（sha1 子集 slice 14 已抽）：normalize_remote
    （host 小写、.git 大小写敏感只剥一次、query/fragment
    不剥、scp 形首冒号/末 @、file: 拒）、origin_url
    （[remote "origin"] 精确节、pushurl 不误认）、
    cached_id、find_marker/git_dir_of（.git 文件
    gitdir: 相对拼 root、原样保留 .. 段）、resolve
    四级回退。read_file/exists/is_directory/realpath/
    root_commit 五注入闭包注明契约；差分真实 fixture
    含真实单提交 git 仓 root-commit 回退。
  - `src/shell_select.rt` ← `lib/shell_select.ml`
    （253 行）全模块：meta 表、name/compatible/login/ps/
    args、gitbash/full/executable/win/unix_shells/
    fallback/select/environment/resolve 缓存、info/list、
    Service transform/reload。platform 显式参数（oracle
    全局值，差分 Unix；Win32/Darwin 分支移植未差分）、
    resolve 缓存 caller 持、Host 六闭包注入
    （is_executable/sys_getenv/is_file/stat_size/
    realpath/read_shells）；.exe 后缀在 Unix 亦剥、
    ".exe" 本身不剥、bin 追加在 PATH 之后、缓存命中
    忽略 SHELL 变化均已钉。filename_util 补 is_relative。
  - `src/codemode_fetch.rt` ← `lib/codemode_fetch.ml`
    （187 行）全模块：idempotent/display（JS String
    形、嵌套数组/对象皆 [object Object]、method 空格
    不 trim）、validate_initial/redirect（file: 大小写
    不敏感拒、凭据拒、无 scheme 文案双空格）、
    redirected_method、origin_of（file:/// 出 file://）、
    encode_uri_component、opencode_headers（末现序、
    后值胜、location[directory]= 子串抑制注入）。

- slice 16（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice16_1216/summary.txt`，
  差分驱动 src/main16.rt + diff16/run_diff16.sh（oracle
  真实 Credential store，Rattle 注入同店序 list），共
  200 行逐字节一致，md5 62ee5a876e0b667d030e435ece1cfca9；
  slice 1–5、7–15 回归仍零 diff、md5 不变，slice 6 仍
  4183/4184 已知 1 ulp libm exp 差不变）。累计 66 移植
  单元（65 全模块 + message_value 子集）：
  - `src/shell_result.rt` ← `lib/shell_result.ml`
    （259 行）全模块：output/interrupted/notice/
    metadata/notification/user_notification、Linux
    信号表、utf16_length（只看 lead byte，0xff 计 2）。
    notice 超时秒数 C %g 六位（999999999ms 出 1e+06）。
  - `src/auth_models.rt` ← `lib/auth_models.ml`
    （198 行）全模块：connections（shared/own 反转、
    env 过滤）、auth_list_output default/json、
    models_output locale 排序。Credential entry/value
    类型 + method_name 子集，store 不移植、list 注入
    （契约：店序条目，调用方反转）。
  - `src/ai_media_outcomes.rt` ←
    `lib/ai_media_outcomes.ml`（257 行）全模块 +
    `src/stream_sse.rt` ← `lib/stream.ml` SSE 子集：
    google outcome、collect incomplete-stream、
    compaction checkpoint、chunk 不变性、image/
    transcription collect。终端嗅探用 stream 严格
    Message.json 解码（首键胜、JSONC 不命中）而非
    json.rt；[DONE] include_done 保留且仍 terminal；
    64MiB 帧错走 Err 载 Framing_error 文案。

- slice 17（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice17_1224/summary.txt`，
  差分驱动 src/main17.rt + diff17/run_diff17.sh（同表由
  diff17/gen_drivers.py 从三片 inc 生成；tool_output oracle
  真实 FS fixture、Rattle 假 FS 镜像），共 714 行逐字节
  一致，md5 83fd2c19d0a7714d618df34b1170c249；slice 1–5、
  7–16 回归仍零 diff、md5 不变，slice 6 仍 4183/4184 已知
  1 ulp libm exp 差不变）。累计 68 移植单元
  （67 全模块 + message_value 子集）：
  - `src/tool_output.rt` ← `lib/tool_output.ml`（326 行）
    全模块：identifier（timestamp 显式、随机字节注入、
    counter caller 持、63 位回绕）、truncate bounded
    重组/marker、byte_boundary（graphemes 注入，契约
    UAX#29 分段、无效字节 U+FFFD 簇）、cleanup 7 天
    严格大于、failure 三形文案映射。FS Host 闭包束注入。
  - `src/credential.rt` ← `lib/credential.ml`（439 行）
    全模块补完（slice 16 类型子集复用同一表示）：codec
    （legacy configuration 合并、public 版删 configuration、
    expires 界 [0,2^53)）、expiring 63 位回绕、store 全套
    （sorted/active_entry 选择、create/activate/update/
    remove 替换、unique_label、connection 顺序、switched
    订阅吞错）。ascending/getenv 注入，invalid_arg 走 Err。
  - `src/plugin_transform_state.rt` group 段补入
    （`lib/plugin_transform.ml` State 573–806 行全段）：
    group/with_group/disable/group_failed；grouped 失败
    detach 全组逆注册序、per-owner notify 去重、report
    一次、failed 后注册 no-op。oracle quirk 保真：dispose
    不摘 group registration，disable 仍 notify 已 dispose
    owner。plugin_transform 域注册表/编辑器段未移植。

- slice 18（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice18_1230/summary.txt`，
  差分驱动 src/main18.rt + diff18/run_diff18.sh（同表由
  diff18/gen_drivers.py 从三片 inc 生成；oracle 替身
  config/snapshot 子集抽取、tui_util 逐字抽取），共 2578 行
  逐字节一致，md5 c9620b90ca77de301087443944ff2e0c；
  slice 1–5、7–17 回归仍零 diff、md5 不变，slice 6 仍
  4183/4184 已知 1 ulp libm exp 差不变）。累计 71 移植
  单元（70 全模块 + message_value 子集）：
  - `src/config_observers.rt` ← `lib/config_observers.ml`
    （310 行）全模块：latest/layers、observe/sources、
    shell/tool_output/snapshot/websearch editor replay 与
    image/compaction/watcher/worktree 即时 apply 的不对称
    保真、websearch 状态机。Config 子集记录投影、Loaded
    Rc<RefCell> 共享句柄、Snapshot transform 闭包注入。
  - `src/media_limit.rt` ← `lib/media_limit.ml`（702 行）
    全模块 + `src/mime.rt` essence 子集 +
    `src/media_limit_wire.rt` ← `lib/media_limit_wire.ml`
    （220 行）全模块：parse 五 pattern、bound/measure
    （system 计量不替换的位置错位 quirk）、learned caps
    service caller 持、wire 历史转换与 append_notes。
  - `src/tui_util.rt` + `src/tui_util_tables.rt`（生成，
    勿手改）← `lib/tui_util.ml` graphemes 子集全表
    （520 条 range）：decode/codepoints/四表判定/jamo/
    graphemes，tool_output 注入契约的生产实现。更正：
    oracle is_extend 含 skin-tone 修饰符
    （lib/tui_util.ml:577，thumb+modifier 一簇）；diff17
    抽取漏该行，slice17 替身「两簇」非 oracle 行为，
    slice17 差分本身不受影响。

- slice 19（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice19_1236/summary.txt`，
  差分驱动 src/main19.rt + diff19/run_diff19.sh（同表由
  diff19/gen_drivers.py 从四片 inc 生成；oracle 替身
  permission/config_load/config/credential/server_seed/
  ai_core 子集逐字抽取，managed_policy.ml 逐字除 effect
  改名 effect_ 因 OCaml 5.3 保留字），共 1532 行逐字节
  一致，md5 fc2ee170f451d3025cdd6c4a186119ff；slice 1–5、
  7–18 回归仍零 diff、md5 不变，slice 6 仍 4183/4184 已知
  1 ulp libm exp 差不变）。累计 75 移植单元
  （74 全模块 + message_value 子集）：
  - `src/ai_llm_request.rt` ← `lib/ai_llm_request.ml`
    （205 行）全模块：tool_entry 编解码（永不失败、
    重复键首匹配、inputSchema 原样保留）、tool_choice
    （%S 转义文案）、tool_result/text_part/message、
    make_request（参数结构体，可选 None/空 Vec）。
  - `src/managed_policy.rt` ← `lib/managed_policy.ml`
    （128 行）全模块 + `src/permission_managed.rt` ←
    `lib/permission.ml` managed/wildcard 子集：
    statements 过滤与 entries rev 序、wildcard DP
    （尾随 " *" 可选组、UTF-16 单位、无效字节每字节
    2 单位、ignore_case 折叠范围）、ignores_case 平台
    注入（os_type + platform_ignores_case 显式参数）、
    plugin_denied scheme 规则、account orgID 回退。
    PolicyEntry 宿主投影注入。
  - `src/flag_service.rt` ← `lib/flag_service.ml`
    （170 行）全模块 + `src/server_seed_flags.rt` ←
    `lib/server_seed.ml` flags 子集（827–955 行）：
    resolve_flags（env all/重复键末胜、last_experimental
    整段末胜、local_only 强制关、source 三档）、
    make 关窗 refresh、changed 只报翻转、重入订阅者
    快照序、start_session_search、gated_tools、registry
    rebuild 计数。entries/getenv/subscribe/start 注入。
  - `src/ai_tool_stream.rt` ← `lib/ai_tool_stream.ml`
    （196 行）全模块 + `src/ai_core.rt` parse_partial
    子集补入（oracle 162–482 行）：Allow 掩码、repair、
    fallback 不查尾内容、原子真前缀、Invalid_argument
    同文案 Err；流 start/append/finish/finish_all，
    missing 泛型、adapter 省略。

- slice 20（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice20_1241/summary.txt`，
  差分驱动 src/main20.rt + diff20/run_diff20.sh（同表由
  diff20/gen_drivers.py 从四片 inc 生成；oracle 替身
  config/config_load/global_paths/system_prompt/snapshot/
  mcp/provider_bedrock/kv/sqlite_store 子集逐字抽取，
  wire 真实 FS fixture、Rattle 假 FS 镜像），共 714 行
  逐字节一致，md5 daabbc407f76ff7cd797fe2266161bed；
  slice 1–5、7–10、12–19 回归仍零 diff、md5 不变，
  slice 6 仍 4183/4184 已知 1 ulp libm exp 差不变；
  slice 11 回归构建失败为既有问题（ai_core slice19
  新增 crate::json 依赖、main11 未声明 pub mod json，
  待修 diff11/gen_drivers.py）。累计 79 移植单元
  （78 全模块 + message_value 子集）：
  - `src/tui_slot.rt` ← `lib/tui_slot.ml`（209 行）
    全模块：replace 边界/嵌套吞没、additive 抑制与
    降级、未知 placement 落 append、slotted/suppressed
    序、compose/mounted_paths，纯函数无注入。
  - `src/tui_graphics.rt` ← `lib/tui_graphics.ml`
    （220 行）全模块：protocol_of_env（getenv 注入，
    咨询序/短路钉住）、kitty APC 分块、sixel palette/
    bands/run 编码；Sys.getenv_opt 绑定不移植。
  - `src/mcp_resilience.rt` ← `lib/mcp_resilience.ml`
    （224 行）全模块 + `src/mcp_types.rt` Mcp 子集
    （类型/decode_skill）：retry/cold_start 63 位回绕、
    canonical_json、saved_key、saved codec、prune
    （now_ms/exec 注入，sql_text 端口内）。
  - `src/config_wire.rt` ← `lib/config_wire.ml`
    （124 行）全模块 + `src/snapshot.rt` 状态子集：
    observer_entries 拍平 integration、create 全域
    apply + cleanup、reload 重置/残留不对称、
    subscribers prepend 序；exists/tool_output Host
    注入。

- slice 21（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice21_1245/summary.txt`，
  差分驱动 src/main21.rt + diff21/run_diff21.sh（同表由
  diff21/gen_drivers.py 从四片 inc 生成；oracle 替身
  plugin_transform State 子集逐字抽取，cache 真实 git
  fixture、Rattle 假 FS/git 镜像），共 692 行逐字节
  一致，md5 671cfb780d7cb474a7045bfd53f162d0；
  slice 1–5、7–20 回归仍零 diff、md5 不变（slice 11
  回归构建已修：diff11/rattle_template.rt 头加
  pub mod json，213 行零 diff、md5 8d5ae50e 不变），
  slice 6 仍 4183/4184 已知 1 ulp libm exp 差不变）。
  累计 83 移植单元（82 全模块 + message_value 子集）：
  - `src/repository.rt` ← `lib/repository.ml`（343 行）
    全模块：parse/parse_remote/validate_branch/
    cache_path/encode_uri_component/same。getenv 注入
    （OPENCODE_REPO_CLONE_GITHUB_BASE_URL）；scp 形
    先于 host/path（example.com:8080/a/b、:a/b、
    file:relative 均 scp 形）、URL 非 github remote
    保原文大小写、file: authority 丢弃均已钉。
  - `src/provider_packages.rt` ←
    `lib/provider_packages.ml`（245 行）全模块：130 行
    表 + 20 条 keyless 表由 diff21/gen_pkg_table.py
    生成（勿手改）；auth_of_string/get 别名/
    package_name/loadable/uses_api_key_auth/
    oauth_token_key（google-vertex-messages 例外）。
  - `src/repository_cache.rt` ←
    `lib/repository_cache.ml`（222 行）全模块：ensure
    clone/refresh/cached、KV attemptedAt 日界、
    record_attempt %.0f bankers、legacy refreshedAt
    不读、fetch/reset 双失败形。git/FS/kv/now_ms 注入
    （Host 闭包束），per-path 锁为 caller 持注册表
    （重入为 Host error，oracle 为死锁）。
  - `src/reference.rt` ← `lib/reference.ml`（230 行）
    全模块：list_of 过滤（invalid/file/坏 branch
    丢弃）、source/infos JSON 字段序、service
    sync_polling→refresh→publish 序、changes 去重
    （desc-only 仍 publish）、小时 timer 刷新重排、
    ensure 失败吞没。ensure/publish/schedule/getenv
    注入，State/changes 复用 slice 10/13 端口。

- slice 22（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice22_1249/summary.txt`，
  差分驱动 src/main22.rt + diff22/run_diff22.sh（gen_drivers.py
  生成；oracle 替身 provider_bedrock sha256 子集逐字抽取、
  tool_glob rg seam 双、tui_util decode 子集；fixture 双侧
  重置、真实 FS），共 259 行逐字节一致，
  md5 b97cf6b68ea3517f14e37129f87758bd；
  slice 1–5、7–21 回归仍零 diff、md5 不变，slice 6 仍
  4183/4184 已知 1 ulp libm exp 差不变）。
  累计 86 移植单元（85 全模块 + message_value 子集）：
  - `src/bus.rt` ← `lib/bus.ml`（286 行）全模块含
    Routing：per-aggregate seq、persist encode、listener
    序/raising 截断、退订 identity token 复刻物理同一、
    所有权快照（created/moved/forked/deleted）、explicit
    location 双达、silent replay 不认领 forked。异常走
    Err 载 Failure payload。
  - `src/session_blob.rt` ← `lib/session_blob.ml`
    （248 行）全模块 + `src/mime.rt` base64 子集补入
    （lib/mime.ml 354–420）：split 去重首胜、kept-inline
    不对称（tool text/plain 不保留）、data: 头 ;base64
    精确结尾、stage 0o700/0o400 与已存保字节、错误串为
    Unix 函数名。FS/Identifier 注入（Host 闭包束）。
  - `src/fs_search.rt` ← `lib/fs_search.ml`（298 行）
    全模块：fff 门（truthy 精确集、.git、HOME）、rg
    argv/分支、walk 跳 .git/深度/symlink、10s 索引缓存
    caller 持、fff_score DP+boosts+loose 兜底、find
    双层。env/rg/readdir/lstat/now 注入。

- slice 23（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice23_1256/summary.txt`，
  差分驱动 src/main23.rt + diff23/run_diff23.sh（gen_drivers.py
  从三片 inc 生成；oracle 替身 tui_input 61–91 逐字抽取，
  fixture 双侧重置），共 1104 行逐字节一致，
  md5 da9188c315e7fcd8531374d1664bcb09；
  slice 1–5、7–22 回归仍零 diff、md5 不变，slice 6 仍
  4183/4184 已知 1 ulp libm exp 差不变）。
  累计 89 移植单元（88 全模块 + message_value 子集）：
  - `src/tui_slash.rt` ← `lib/tui_slash.ml`（301 行）
    全模块 + Tui_input option 子集内嵌（61–91 行）：
    registry 39 条、resolve 精确字节首胜、completion
    三源不去重/stable 字节序/display 填充含 alias 长、
    server 覆盖 builtin、mini 精确隐藏与 :mcp 后缀。
    纯函数无注入、无异常面。
  - `src/background_jobs.rt` ← `lib/background_jobs.ml`
    （303 行）全模块：caller 持 Registry/Job 共享句柄、
    auto id 单 counter、poll Running 写 body、cancel
    Already_finished 永不返回、claim 幂等、watch 改
    watch_step 步机（宿主 0.2s 重复）、blocking/hint
    age≥3.0。时钟/回调注入，回调 Err 在 oracle
    try/with 处吞。
  - `src/debug_log.rt` ← `lib/debug_log.ml`（305 行）
    全模块：env/args 启用集、redact 前缀/敏感键/scheme
    全规则、truncate、init 幂等/ensure 只走 env/
    announce 不对称、0o600 与三行头。Host 闭包束注入
    env/clock/FS，caller 持状态。

- slice 24（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice24_1304/summary.txt`，
  差分驱动 src/main24.rt + diff24/run_diff24.sh（gen_drivers.py
  从三片 inc 生成；oracle verbatim 拷贝，project_id 为
  7–74 行 sha1 子集抽取、runner_dep_* 为替身子集抽取，
  drive oracle 真实 socket），共 2430 行逐字节一致，
  md5 10c14d46844ab592763be5fddc2d66bf；
  slice 1–5、7–23 回归仍零 diff、md5 不变，slice 6 仍
  4183/4184 已知 1 ulp libm exp 差不变）。
  累计 92 移植单元（91 全模块 + message_value 子集）：
  - `src/mime.rt` ← `lib/mime.ml`（476 行）全模块补完
    （essence/base64 子集升全，签名不变）：detect_media_type/
    detect_media/detect/is_text/extension 表与 alias/
    detect_media_from_base64/audio_video/is_textual。RIFF
    未知 form 不回落而 FORM 回落、ftyp compatible 仅 generic
    品牌扫、EBML 针界 4..64、AAC 先于 MPEG、嵌入 PDF
    条件、is_text 截断 UTF-8 只查形状、base64 空白剥离
    触发界均已钉；纯函数无注入无异常面。
  - `src/drive_ui.rt` ← `lib/drive_ui.ml`（288 行）
    全模块：capabilities/handshake/handle/dispatch/
    parse_endpoint/header_value/serve_client/start/stop。
    Harness 五闭包（Raise::Failure 被 dispatch catch 转
    错误帧、Raise::Other 传播）、socket Host 闭包束注入、
    serve_client 步机（喂块→writes/closed）、start 不起
    线程 accept_step 一迭代宿主契约。offeredVersions 只认
    Number "1" 精确源文本、无 id 成功不发送但副作用执行、
    parse_endpoint int_of_string 全语法、bind 端口截断
    16 位均已钉。
  - `src/runner_multistep.rt` ← `lib/runner_multistep.ml`
    （230 行）全模块：ask_of_mode/create 统计 emit/
    maybe_compact/prompt/drain/三 surface outcome 映射。
    Permission/Session_runner/Compaction/store/Acp 全
    注入投影（句柄 token、reply/plan/stop_reason 闭包），
    stats/last_compaction caller 持共享句柄；事件序、
    计数先于 on_event、admit Error 短路、reason 文案、
    无 try/with 异常传播均已钉。

- slice 25（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice25_1313/summary.txt`，
  差分驱动 src/main25.rt + diff25/run_diff25.sh（gen_drivers.py
  从三片 inc 生成；oracle verbatim 拷贝，
  oauth_refresh_dep_message.ml 为 Identifier.ascending
  确定性替身，deps/file_access oracle 真实 FS fixture），
  共 1021 行逐字节一致，
  md5 6c0e7b19df8c58688a5daaeb684b90b2；
  slice 1–5、7–24 回归仍零 diff、md5 不变，slice 6 仍
  4183/4184 已知 1 ulp libm exp 差不变）。
  累计 95 移植单元（94 全模块 + message_value 子集）：
  - `src/deps.rt` ← `lib/deps.ml`（320 行）全模块：
    find_tool/check/first_run/gate/install。ffmpeg 覆盖
    权威与二次咨询、rg 下载版回落、getenv 缺省不对称、
    manager 看不到 bin/覆盖、first_run_message 双查与
    optional 行先求值、gate 首跑四查均已钉；Host 闭包束
    注入 which/FS/exec，Query 镜像可选参数。
  - `src/file_access.rt` ← `lib/file_access.ml`（320 行）
    全模块：resolve/resolve_path/windows_path/
    external_boundary/project_root/real_prefix/key/always/
    parent。词法 root-relative、win32 C:/foo 拼 directory
    quirk、resolve 永不 win32、双 contained internal、
    real_prefix 深度/loop/NUL 均已钉；Unix 三探针 FsHost
    注入，type/exists Rc 闭包。
  - `src/oauth_refresh.rt` ← `lib/oauth_refresh.ml`
    （329 行）全模块：expiring/lock/refresh/endpoint/
    外部缓存/resolve。pending 重入、meanwhile discard
    判据、empty-token on_updated、invalid_grant 文案、
    scope 切分、缓存严格界、resolve 不传注入时钟 quirk
    均已钉；复用 credential/json，store/锁/时钟/send/
    fetch 注入，pending caller 持。

- slice 26（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice26_1322/summary.txt`，
  差分驱动 src/main26.rt + diff26/run_diff26.sh（gen_drivers.py
  从 inc 对生成；oracle verbatim 拷贝，探针
  diff26/probe_plugin_transform.ml 612 行先行），
  共 702 行逐字节一致，
  md5 718b9c64e59fdd581eb27bdd42a83a02；
  slice 1–5、7–25 回归仍零 diff、md5 不变，slice 6 仍
  4183/4184 已知 1 ulp libm exp 差不变）。
  累计 96 移植单元（95 全模块 + message_value 子集）：
  - `src/plugin_transform.rt` ← `lib/plugin_transform.ml`
    域段（1–572、816–1174 行，约 940 行）全模块补完
    （State 573–815 在 plugin_transform_state.rt）：
    agent/command/skill/provider/model 五编辑器、泛型
    Registry、client/reverse_handler、seed 解析六函数、
    editor_ref 五个、create_registry/registry_*/
    seed_json/apply_snapshot。重复键全替换/全删、clone
    首位末值去重、force id 前置、非对象 update 原样、
    provider entry 创建副作用与抛错 phantom、model
    list 重复 provider 重复输出、register 不立即调用、
    seed 形状不对称、seed_json model.providers 用当前
    providers、apply_snapshot 五域 FIFO 事件序/dispose
    逆序/相同 snapshot 仅 provider+model 重发均已钉；
    update/client/on_event/report 异常走 Err 载 Failure
    payload，client 双层 Result。
  - `src/plugin_transform_state.rt` 两处修正：增补
    changes_result（fallible 版 changes，published 先
    更新再 notify）；batch 通知序 LIFO→FIFO（oracle
    cons+List.rev 为最旧先发，slice 10/17 单 State
    batch 未暴露，apply_snapshot 五域事件序暴露，
    回归 slice 10/17 仍零 diff）。


- slice 27（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice27_1329/summary.txt`，
  差分驱动 src/main27.rt + diff27/run_diff27.sh（oracle
  替身由 diff27/gen_stubs.py 逐字抽取，探针
  diff27/probe27.ml 329 行先行），共 404 行逐字节一致，
  md5 72d041a14f94c9d425260fb9411a7b66；slice 1–5、7–26
  回归仍零 diff、md5 不变，slice 6 仍 4183/4184 已知
  1 ulp libm exp 差不变）。累计 99 移植单元
  （98 全模块 + message_value 子集）：
  - `src/identity_wire.rt` ← `lib/identity_wire.ml`
    （235 行）全模块 + Identity 子集（info_of_json/
    error/referenced/fill/bearer/request_headers/owns/
    rejected/claims/sign_in_status/sign_in_label +
    Oauth_exec.base64url_decode）与 Mcp_wiring
    integration_id 子集：configured/providers 替换移
    末位、command/unknown 清 methods、oidc 单 sign-in
    + shared 连接逆序 prepend、required 且无 saved 才
    needs_auth、provider_headers token 先行且引用时
    filled 原样（含旧 Authorization）、MCP identity
    凭据落 identity:<id> 而注册仅 oidc。Config/
    Auth_login/Connect/Mcp 投影（Method 对 form 字段
    类型泛型），create_service 注入。
  - `src/jsonc_edit.rt` ← `lib/jsonc_edit.ml`（363 行）
    全模块 + `src/config_update.rt` ←
    `lib/config_update.ml`（319 行）全模块：重复键末
    occurrence 替换/删除、key 转义朴素解码（\n 键
    名为 anb、\u0061 不命中）、trailing comma 插入
    末键/中间键换行不对称、非对象中间值整段替换、
    patch last-key-wins、legacy agent/mode 原地编辑
    与 variant 拆分、title small_model 空 agents.title
    保留、update 选最后存在候选。FS Host 闭包束注入
    （stat/read/exists/mkdir/write/current），
    update_lock 为 caller 持 token。
  - `src/tui_util.rt` width/ansi/path 段补入（oracle
    50–88 + 937–1656，wide 表 108 range 生成入
    tui_util_tables.rt）：cp_width/grapheme_width/
    strip_ansi/string_width（ZWJ/keycap/VS16/RI 才走
    grapheme 路径）、titlecase/locale_number（K/M 界、
    int_of_float 越界 0、string_of_float %.12g）、
    take_width ANSI 透传+reset、truncate_basename/
    truncate_file_path（drive/UNC root）、wrap_rows/
    wrap_cursor、path-format 全段。tui_util 余
    timing/clamp/utf8 助手与 1657–2291 未移植。

- slice 28（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice28_1341/summary.txt`，
  差分驱动 src/main28.rt + diff28/run_diff28.sh（三片
  inc 对在 diff28/generation|tsp|tui/，探针先行），共
  1725 行逐字节一致，md5 6f44748538eec18ed458e14288e816a9；
  slice 1–5、7–27 回归仍零 diff、md5 不变，slice 6 仍
  4183/4184 已知 1 ulp libm exp 差不变）。累计 102
  移植单元（101 全模块 + message_value 子集）：
  - `src/generation.rt` ← `lib/generation.ml`（337 行）
    全模块：虚拟毫秒时钟 drive/wait/result_events、
    polling/duration 解析与 format_duration、observation
    JSON。首 poll t=0、poll 严格在 deadline 前、
    interrupt 仅 sleep 内 now<at<=until、take emit 后查、
    终态恒经 route.result 取值、NaN/inf 按 OCaml 多态
    min/max。route/emit/expand 闭包注入（Ready/Hang），
    异常走 Err 全传播（oracle 无 try/with）。
  - `src/tool_schema_projection.rt` ←
    `lib/tool_schema_projection.ml`（392 行）全模块：
    gemini/moonshot sanitizer、cut_loops $ref 切环、
    object_root 塌缩、sanitizer 选择（显式>protocol>
    模型名，未知阻断回落）、tools namespace 递归、
    empty_input/strip_schema_key/issue 文案。纯函数，
    唯一注入 validate 闭包（Issues/Thrown 两通道）。
  - `src/tui_util.rt` 余部收尾（1266→2437 行，全模块
    2291 行闭合）：timing_log（env/now/append 注入）/
    clamp/map_tail/take_tail、utf8 助手、1657–2291
    filetype（表生成入 tui_util_tables.rt）/marquee/
    model/session/permission/error-details/collapse/
    parse/traits。唯一偏离 session_family 环输入
    oracle 不终止、端口 seen 守卫终止。

- slice 29（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice29_1347/summary.txt`，
  差分驱动 src/main29.rt + diff29/run_diff29.sh（四片
  inc 对在 diff29/jsonfix|usage_limits|server9|ai_speech/，
  探针先行），共 1503 行逐字节一致，
  md5 9a739e901e4704ed2bf596199743c261；
  slice 1–5、7–28 回归仍零 diff、md5 不变，slice 6 仍
  4183/4184 已知 1 ulp libm exp 差不变）。累计 105
  移植单元（104 全模块 + message_value 子集）：
  - json 修复：`src/json.rt` float_of_string_opt 本体
    跳前导 C isspace（space/\t/\n/\x0b/\x0c/\r，符号前
    亦可；尾随与符号后空白仍拒），对齐 oracle；
    generation.rt 本地 wrapper 删除直调。差分 83 行
    （直测 + as_float/equal + duration VT 形）。
  - `src/usage_limits.rt` ← `lib/usage_limits.ml`
    （346 行）全模块：budget/meter 解码、read_budgets/
    read_go、announce 节流、get。Credential 投影、
    Identity.parse_iso8601_ms 与 Connect console 两函数
    注入（头注契约，oracle 逐字抽取替身）；raising 点
    走 Err 全传播永不转 Unavailable。
  - `src/server9.rt` ← `lib/server9.ml`（352 行）
    全模块：follow 队列/backoff/reindex/catch-up、race
    guard、stats SQL、静态资产/content-type/CSP/theme
    preload/etag/If-None-Match/brotli。caller 持状态
    步机（wait_idle 改 step + 广播点契约）、事件
    identity token、etag int_of_string 抛错走 Err。
  - `src/ai_speech.rt` ← `lib/ai_speech.ml`（399 行）
    全模块：describe 三 provider、check_unsupported、
    classify 三方、parse_record/records_of_chunks。
    纯函数无注入无异常面；?speed/?language 以
    Option<Option<_>> 镜像。

- slice 30（2027-01-02，证据
  `~/workspace/ococ-sla/evidence/rattle_slice30_1355/summary.txt`，
  差分驱动 src/main30.rt + diff30/run_diff30.sh（三片
  inc 对在 diff30/skill_discovery|openapi|qr/，探针先行），
  共 1396 行逐字节一致，
  md5 170e9402742db8e5468436273062abf7；
  slice 1–5、7–29 回归仍零 diff、md5 不变，slice 6 仍
  4183/4184 已知 1 ulp libm exp 差不变）。累计 108
  移植单元（107 全模块 + message_value 子集）：
  - `src/skill_discovery.rt` ← `lib/skill_discovery.ml`
    （374 行）全模块：index 解码、fetch 重试、pull
    缓存/staging swap、pull_memoized。sha1_hex 实为
    MD5（端口内实现）；Http_engine.split_head 旧 index
    切分 bug-for-bug 保真；Host 闭包束注入
    http/sleep/random/FS，pull_cache caller 持。
  - `src/openapi.rt` ← `lib/openapi.ml`（402 行）
    全模块：lift 参数 description、canonical/shape、
    collapse/stabilize 匿名改名（sha256 12hex）、
    base64/gunzip、document/web。Openapi_snapshot 与
    Global_paths.current 注入，run_gzip 宿主闭包，
    cache caller 持；canonical/stabilize 抛错走 Err。
  - `src/qr.rt` ← `lib/qr.ml`（416 行）全模块：
    ECC L byte mode、版本 1–40 最小选择（最大 2953
    字节）、8 掩码 penalty 选优、format/version 信息、
    svg/unicode 渲染。纯函数无依赖；raising 点走 Err
    载 Invalid_argument 文案。

## 下一步

skill_discovery、openapi、qr 全模块已落地。剩余盘点：
cat-sla/lib 270 模块 337213 行，已移植全模块 107 个
（25553 行，7.6%），剩余 163 模块 311660 行。
下一片候选（小模块/依赖已就绪优先）：
api_with 403 / connect_exec 413 / wellknown 415 行；
mcp_skill 421 / worktree_wire 424 / form_elicitation
433 行。
每片先探 oracle 钉语义、子集优先，差分入 evidence。
证明模式（verdict）暂不用，日常 --unproved。
