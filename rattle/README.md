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

## 下一步

Json、Message/Message_json、fuzzy 全模块已落地，serve
线消息编解码与模糊排序入口已通。下一片候选（按 serve
依赖序）：session_usage 185 行（只依赖 Message）；
server_auth 140 行（需先抽 Provider_bedrock 的
sha256/hmac 子集）；location 47 行（resolve 注入闭包，
Project 不必先移植）。location_watcher_policy 依赖
Plugin_transform/State。每片先探 oracle 钉语义、子集
优先，差分入 evidence。证明模式（verdict）暂不用，
日常 --unproved。
