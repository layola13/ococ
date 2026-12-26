# 发布打包核对记录

原版证据（只读纯文本，未编译/运行原版源码）：

- 原版 `install` 脚本：选项 `-h/--help`、`-v/--version <version>`、
  `-b/--binary <path>`、`--no-modify-path`；安装目录
  `$HOME/.opencode/bin`；产物名 `opencode`（Windows `opencode.exe`）；
  另建 `opencode2` legacy shim；按 shell（fish/zsh/bash/ash/sh）写
  PATH 配置；`GITHUB_ACTIONS` 时追加 `$GITHUB_PATH`；结尾 banner 与
  `OpenCode includes free models, to start:` 文案。
- 原版下载形状：平台包 `@opencode/cli-<target>`，文件
  `cli-<target>-<version>.tgz`，解包后取 `package/bin/opencode`；
  target 为 `<os>-<arch>`（linux/darwin/windows × x64/arm64），
  x64 无 AVX2 加 `-baseline`，Linux musl 加 `-musl`。
- 原版 `packages/cli/package.json`：name `@opencode/cli`、
  version 与对齐目标一致（2.6.6，par206 起；此前 2.5.1）、license MIT、bin opencode/opencode2、
  files 只含 bin。
- 原版 `script/release.ts` / `script/pack.ts`：版本号语义
  major/minor/patch 或显式 semver，产物进 dist。

## 本实现

- `release/build.sh`：`dune build --profile release bin/main.exe`
  （public_name 已是 `opencode`），按原版 target 命名打
  `dist/cli-<target>-<version>.tgz`，包内 `package/bin/opencode`
  （755）+ `package/package.json`（name `@opencode/cli-<target>`、
  version、license、bin、files）；版本默认取 `lib/cli.ml` 的
  version，可用 `-v/--version` 或 `VERSION` 覆盖，`--out` 改输出目录。
  同时复制 `install.sh` 到 dist，并生成 `checksums.txt`
  （sha256sum 格式，含 tarball 与 install.sh）。
- glibc 下限 2.31（Ubuntu 20.04 / Debian 11，与原版一致）：构建机
  24.04/glibc 2.39 产物原本最高 GLIBC_2.38。超过 2.31 的符号全部来自
  预编译 OCaml runtime/crt：fmod/hypot（libm 新默认）、__isoc23_strtol、
  pthread_*/dl*/forkpty/__libc_start_main（2.34 libpthread/libdl/libutil
  并入 libc）、pthread_sigmask（2.32）、stat64 家族（2.33）。
  `lib/pty_stubs.c` 本地定义这些符号，经 dlvsym（本对象内 .symver 钉
  GLIBC_2.2.5）转发宿主实现；release 链接加 DT_NEEDED
  libdl/libpthread/libutil 供 ≤2.31 宿主查找。实测产物最高
  GLIBC_2.29；`release/build.sh` 构建后 objdump 校验，超过 2.31 直接
  失败。无需 docker/musl/zig/交叉工具链，不内嵌依赖。
- release 体积：dune release profile 仍带 -g（ocamlopt 4.14 无 flambda
  -O2，C stub 走 gcc -O2，inline 默认 1.25），产物 36.8MB 中 debug_info+
  symtab/strtab 约 12MB、export-dynamic 的 dynsym/dynstr 与 PIE 的
  193k 条 RELATIVE 重定位约 7.7MB。build.sh linux release 改
  -no-pie + --no-export-dynamic（应用不用 Dynlink）并 strip 暂存产物
  （debug 分离为 dist/opencode-<target>.debug）：17.1MB，tgz 6.2MB，
  --help 启动约快 25%。catalog 快照已 gzip+base64 嵌入（589KB）。
- `release/install.sh`：选项、安装目录、shim、PATH 处理、banner
  与原版一致；`--binary` 本地安装与原版一致。下载路径从
  `OPENCODE_RELEASE_BASE_URL` 取 `cli-<target>-<version>.tgz`，
  未指定版本时读同目录 `latest.txt`；若发布目录有
  `checksums.txt` 则校验 sha256 后再解包。
- `lib/release.ml`：channel/version 语义（packages/script：env
  channel、非 preview 版本推 latest、分支 sanitize/detached、
  preview 版本 `0.0.0-<channel>-<build>`、release 输入
  major/minor/patch/显式 semver）、升级通道 URL（updater：
  channel sanitize、encodeURIComponent、brew homebrew 分布、
  brew-core formulae API、install 的 latest metadata 端点）、
  install target 探测（Rosetta、Windows ARM 模拟、baseline
  linux/darwin/windows、musl、SSE4.2/POPCNT 与 AVX CPU 门）、
  npm registry 解析与包名迁移（@opencode / @opencode-ai）、
  pack 形状（wrapper/binary package.json、tarball 名、standalone
  archive 名与选择、binary 版本一致性错误文案）、install 布局
  （目录、opencode2 shim、shell config 候选、PATH 命令）。
- `release/install.sh` 探测补齐 Rosetta / Windows ARM /
  darwin+windows baseline（与原版一致）；`release/build.sh`
  另产 `latest.txt` 与 standalone archive
  （linux `opencode-<target>.tar.gz` 固定时间戳、其余 zip），
  checksums 覆盖之。
- `ocaml_opencode.opam`：补 `notty >= 0.2.3` 依赖（lib/dune 已用
  notty/notty.unix；notty 要求 OCaml < 5.4，与 4.14.1 目标一致），
  dune >= 3.0，补 install 段。

## 差距

- OCaml 版未发布到原版 npm 包（`@opencode/cli-<target>`）与
  opencode.ai 更新接口，install.sh 不发明默认下载源：下载需
  `OPENCODE_RELEASE_BASE_URL`，版本发现用 `latest.txt` 代替原版
  update API；下载进度条已按原版复刻（width 50 ■/･、content-length
  轮询、隐藏光标、windows/非 TTY 回退 curl -#），CPU 能力拦截只在
  `lib/release.ml` 纯层（OCaml 产物不依赖 SSE4.2，install.sh
  不拦截）。
- 只构建当前机器 target：原版 Bun 单机交叉编译 12 target
  （linux/darwin/windows × arm64/x64 + baseline/musl），OCaml 需
  每 triple 一套交叉工具链，未验证；`release/build.sh
  --list-targets/--target` 已按原版矩阵校验命名，跨 target 明确
  报错不假装产物。签名/公证只做形状（codesign argv、entitlements、
  notarytool/stapler、Authenticode 校验判据），真签名需 Developer ID
  / Windows 证书，未执行。渠道渲染形状已备（Homebrew formula、
  AUR PKGBUILD/.SRCINFO、WinGet manifests、Docker skopeo argv、
  publish_update body），未真发布；原版无 scoop 渠道（Windows 为
  winget，提交在原版亦暂停），不发明。
- 产物是动态链接的 OCaml native binary（依赖系统 libc），
  与原版 Bun 单文件自包含产物不同；musl/baseline 命名已对齐，
  但对应构建环境未验证。

- 批11 补齐（lib/release.ml 纯层 + test_release3）：12 target 矩阵/
  选择/triple/native 包名、进度条渲染与门控、macOS 签名三 target/
  entitlements/identity 解析/codesign+verify argv（dry ad-hoc）、
  notarize/staple argv、Windows Authenticode 判据、渠道清单
  （npm/opencode/homebrew/aur）、Homebrew/AUR/WinGet/Docker 渲染与
  publish_update body；install.sh 进度条与原版同形；build.sh
  target 矩阵校验（版本解析随 cli_wire 修正）。

- 0.1.13 sqrequest 打包：`release/build.sh` 同一 release profile
  构建 `sqrequest/sqrequest.exe`，与主二进制同放
  `package/bin/`（`opencode` + `sqrequest`，Windows 加 .exe），
  两者都 strip、debug 分离（`opencode-<target>.debug` +
  `sqrequest-<target>.debug`）、glibc 2.31 objdump 校验；
  standalone archive 同含两者，checksums 覆盖全部产物，
  package.json bin 含 sqrequest。`install.sh` 下载/本地
  `--binary` 两路都把 sqrequest 装到主二进制同目录
  （transport auto 同目录发现优先 sqrequest），`latest.txt`
  仍由 build.sh 写、install.sh 读。系统无需安装 Bun/Node；
  `lib/deps.ml` 不再报告 bun 缺失。CI（.github/workflows/
  test.yml）构建 sqrequest 并跑全量 runtest。

- 0.1.191 第三方二进制评审处置（逐项核实后）：
  1. 动态符号污染（真）：glibc-floor 转发壳（dlopen/pthread_*/
     __libc_start_main 等 24 个）虽有 --no-export-dynamic 仍进
     .dynsym。壳定义改 hidden visibility，只绑可执行文件内引用；
     stderr COPY 重定位来自预编译 runtime 的非 PIC 引用，保留。
  2. sqrequest 隐藏 glibc 下限（真）：主二进制有 DT_NEEDED
     libdl/libpthread/libutil pins，sqrequest 漏了，≤2.31 宿主
     加载期即失败。sqrequest/link_flags.ml 补同款 pins；
     OCC_TERMUX 补进 bin/sqrequest dune env 依赖（切换须重链）。
     本机无 docker，未做 2.31 容器实测；以 DT_NEEDED +
     objdump 最高 GLIBC 版本 ≤2.31 为据，CI 容器门待补。
  3. CET 半截（真，取舍）：OCaml 生成代码无 endbr64 且无 IBT
     GNU_PROPERTY，启用 IBT 会在间接调用 OCaml 代码时 fault；
     C 桩改 -fcf-protection=none 不再留半截 endbr64（预编译
     runtime 的 endbr64 仍在，无强制即 NOP）。
  4. C 桩 -O0（真）：dune foreign_stubs flags 覆盖 profile
     c_flags，release 下桩实际 -O0、fortify 失效。lib/c_flags.ml
     + sqrequest/c_flags.ml 显式 -O2，glibc Linux 加
     -fstack-protector-strong -D_FORTIFY_SOURCE=3（musl/bionic/
     macOS/Windows 不加）。
  5. 工具链/分发（部分真）：Ubuntu 22.04 + OCaml 4.14.1 是
     glibc 2.31 地板与低配定位的既定取舍，升 OCaml 5 另议；
     x86-64 baseline 同理（低配机）。release/build.sh 本就有
     checksums.txt 与 .debug 分离，CI artifact 缺失已补
     （.tar.gz.sha256 + Linux debuginfo artifact）。签名/
     attestation 仍未做（需证书/发布渠道决策）。
  6. PIE 重定位膨胀（既定取舍）：默认保留 PIE/ASLR。另加
     linux-x64 no-pie 变体资产（不替换默认）：release/build.sh
     --no-pie 产出 opencode-linux-x64-nopie.tar.gz，CI
     macos.yml 同 runner 加一条 leg 同 gate，ELF 类型断言
     （nopie=EXEC / 默认=DYN，双二进制）。实测同代码同机
     （160x45、全新 HOME、静置 15-30s）：PIE idle RSS
     24.4-24.7MiB、no-pie 17.1-18.8MiB（约 -6~7）；--help
     峰值 38.3 -> 32.4MiB；strip 后 37.7 -> 29.9MB、tar.gz
     13.0 -> 11.4MB。注意绝对 idle 数随机器/HOME/回收压力
     浮动数 MiB（对方机报 PIE 21.2 / no-pie 13.3，差值
     7.9 与我方一致）；我方口径下 no-pie 单开关达不到
     16MiB。代价：失去 ASLR。Android 必须 PIE，不做变体。
  7. Lite 档位构建参数（2026-12-24）：release/build.sh --mem 16
     / --mem 10（linux-x64 only，隐含 -no-pie）产出
     opencode-linux-x64-lite16m.tar.gz /
     opencode-linux-x64-lite10m.tar.gz，随原版同 Release 发。
     lite 是源码级裁剪（保留侧引用 sever 到 lite_stub、catalog
     外置 catalog.bin 随包），运行时 flag 做不到（条件分支会把
     全模块链回来），故 lite 源码在 lite-split-16M /
     lite-split-10M 分支、持续合并 main 同步，build.sh --mem
     导出对应分支树用其自身 build.sh 构建。默认构建不变（PIE、
     全功能）。--mem 16 砍 web/acp/generate/console/browser，
     idle 实测 15.41/15.43MiB；--mem 10 只留对话+工具，完整
     TUI idle 中位 9.89MiB、行式 home 6.27MiB（160x45、新
     HOME、静置 15s、5 测；主进程口径，子进程另计）。
     运行时 --mem <MB> 是另一回事：GC/缓存档位（Full/128/64/
     32/16/10），全功能构建加 --mem 10 不砍模块、达不到 lite
     idle。lite 包失去 ASLR 且缺被砍功能（显式报 lite
     unavailable，不静默假装）。
  8. Lite 五平台（2026-12-24，0.1.194）：五平台全出
     lite16m/lite10m 资产随原版同 Release。CI lite 腿
     checkout lite-split-<tier>M 分支构建（OCC_LITE_COMPACT=1，
     catalog.bin 随包），同 real-test gate。平台差异：
     linux x64/arm64 -no-pie（失 ASLR）；darwin-arm64
     dead_strip、保留 PIE；windows-x64 保留 PE ASLR
     （不关 dynamicbase）；android musl static-pie 必须
     PIE。idle 档位数字只在 linux-x64 实测过线（见上条）；
     其余平台 CI 报 idle 实测（bench/lite_idle.py /
     windows pipe 口径），档位名是源码裁剪档，不保证
     各平台 idle 同数。Android 真机 lite 未验。
     CI idle 实测（2026-12-24 首跑）：darwin-arm64
     lite16 median 22.75MiB、lite10 17.48MiB（ps rss，
     PIE 保留，档位名不等于 mac idle）；linux/win/android
     lite 腿 gate 全绿，数字见各 run log。

  9. 去 no-pie（2026-12-24 用户令）：体积已降下来，lite
     全平台默认 PIE 保 ASLR，CI nopie 变体腿删除，
     build.sh --mem 不再隐含 -no-pie。linux lite idle
     将高于此前 -no-pie 实测（11.11/9.03MiB），idle 步
     改 print-only。0.1.194 的 linux lite 资产仍是
     -no-pie 构建，下一版起 PIE。--no-pie 手动 flag 保留。

## 平台同步审计与资产完整性门（2026-12-26）

背景：0.1.204 只发 Linux x64（小版本规则：小修复只发 Linux
x64，五平台只用于致命修复/功能大改/性能大增）。其余平台仍停
在 0.1.194，且 0.1.194 的 darwin-arm64 full 资产缺失
（macos-15 runner 排队取消该腿），当时没有任何完整性检查
拦下。本节是审计结论 + 防再犯的检查门；**本审计不授权发
五平台 0.1.204**，五平台同步仍须符合上述用户规则并由用户
拍板。

### 各平台腿现状（ec756636 = v2.6.6-0.1.204 时点）

| 平台腿 | workflow | runner | CI artifact 名 | 触发 | gate | 已发版本 |
|---|---|---|---|---|---|---|
| linux-x64 full/lite16m/lite10m | macos.yml（名 macos-arm64，含 linux 腿） | ubuntu-22.04 | special-opencode-fast-linux-x64[-lite16m\|-lite10m] | push main/windows + workflow_dispatch | Real-test gate + lite idle（print-only） | 0.1.204 |
| linux-arm64 full/lite16m/lite10m | macos.yml | ubuntu-24.04-arm | special-opencode-fast-linux-arm64[-lite16m\|-lite10m] | 同上 | 同上 | 0.1.194 |
| darwin-arm64 full/lite16m/lite10m | macos.yml | macos-15 | special-opencode-fast-darwin-arm64[-lite16m\|-lite10m] | 同上 | 同上 | 0.1.194，full 缺失 |
| windows-x64 full/lite16m/lite10m | windows.yml | windows-latest | special-opencode-fast-windows-x64[-lite16m\|-lite10m]（.zip） | push main/windows + workflow_dispatch | Windows real-test gate（ConPTY）+ idle report-only | 0.1.194 |
| android termux-musl-arm64 full/lite16m/lite10m | android.yml musl-static job | ubuntu-24.04-arm（Alpine musl 容器） | special-opencode-fast-android-termux-musl-arm64[-lite16m\|-lite10m] | push android/main + workflow_dispatch（main push 只跑 musl 三腿；legacy glibc package/gate/emulator 仅 android 分支/dispatch） | Termux gate（Play 式，44x24） | 0.1.194 |
| 全量 runtest | test.yml | ubuntu-22.04 | — | push main + pull_request | dune build + runtest baseline（只对新增失败变红） | — |

审计发现：

- 没有任何 workflow 有 tag 触发；Release 资产靠人工从 CI
  artifact 收割改名上传，没有完整性门——这是 194 darwin
  full 缺失能一路发出去的直接原因。
- lite 腿 checkout lite-split-16M / lite-split-10M 分支树
  构建（源码级裁剪），full 腿用触发 commit；五平台同步前
  必须确认 lite 分支已合并到发布 commit，否则 lite 资产
  是旧代码。
- 资产命名惯例不统一（2026-12-27 对真实 Release 资产清单
  实跑核实，检查器首版因此误报 194 为 3/15）：0.1.204
  linux-x64 为 opencode-linux-x64[-lite16m|-lite10m].tar.gz；
  0.1.194 五平台全部为 opencode-fast-<平台>*（含 windows
  .zip 与 android termux），另有 cxu 插件 tgz 与
  opencode-fast-linux-x64-nopie.tar.gz 两个 extra；CI
  artifact 名为 special-opencode-fast-<平台>*。检查器按
  「槽位」验收，每槽接受 opencode-<平台>、
  opencode-fast-<平台>、special-opencode-fast-<平台>
  三种前缀；真实 194 清单现报 payload 14/15、只缺
  darwin-arm64 full。
- checksums 清单 194 与 204 都没有随 Release 上传（只在
  本地 dist 目录里）。检查器默认要求清单是面向今后的
  发布规则：发版时把 checksums-<版本>.txt 一并上传；
  审计历史版本用 --allow-no-checksums 把缺清单降为
  note，payload 完整性仍强制。
- 插件包（cxu/cxu-savmtool/swarm/savm-safe/priten-rule）
  目前只有 linux-x64 形态
  <name>-plugin-<版本>-linux-x64.tgz，随小版本 Linux 包
  发；五平台大版本按用户规则带全部插件，用检查器
  --with-plugins 把这 5 个包纳入期望集。

### 期望资产集（检查器口径）

- linux-x64（小版本）：8 个 payload =
  opencode-linux-x64{,-lite16m,-lite10m}.tar.gz + 5 个
  插件 tgz，外加 checksums-<版本>.txt 清单且条目覆盖
  每个 payload。依据：0.1.204 真实 Release 资产清单
  （8 个 payload，无 checksums 资产，见上）。
- five-platform（大版本）：15 个 payload = 5 平台 ×
  full/lite16m/lite10m，外加 checksums 清单。依据：
  0.1.194 真实形态（16 个资产 = payload 14/15 +
  cxu 插件 + nopie extra，无 checksums 资产，
  darwin-arm64 full 缺失）。--with-plugins 时再加 5 个
  linux-x64 插件包，共 20 个 payload。

### 发布清单（每次发版必走）

1. hi 闸门（真实 TUI + iceman，含旧 HOME）与 stabcheck
   照旧，本门不替代。
2. 收割资产用 `release/harvest_assets.sh --version <版本>
   --mode linux-x64 <artifact目录> <发布目录>`（五平台改
   `--mode five-platform --with-plugins`）：把 CI artifact 的
   special-opencode-fast-* / 0.1.194 的 opencode-fast-* /
   canonical opencode-* 三种命名统一成 opencode-<槽位>，
   同槽位双份、旧版插件包、未知包（如已退役 nopie）、错
   扩展名直接报错且不产生半成品目录，sidecar/debuginfo
   跳过并报告；--mode 时连带生成 checksums 并跑完整性门
   --strict。手工收割时则先生成 checksums 清单再跑完整性
   门，FAIL 不许发：
   `release/make_checksums.sh --version <版本> <目录>` 写
   `checksums-<版本>.txt`（覆盖目录内全部 payload，排除旧
   清单自身；build.sh 的 checksums.txt 只覆盖单平台产物，
   收割目录必须用这个生成，194/204 清单没上传正是缺此步）。
   然后 `release/check_release_assets.sh --version <版本> --mode linux-x64 <目录>`，
   五平台大版本改 `--mode five-platform --with-plugins`。
   门禁对目录输入还验哈希值：清单生成后资产被替换/重收割
   会报 CHECKSUM MISMATCH 并点名。清单文件（每行一个名字）
   输入只验条目名。checksums-<版本>.txt 随资产一并上传；
   install.sh 下载后先找这个名字验哈希、再退 plain
   checksums.txt（此前只找后者，清单按新规上传时校验会被
   静默跳过；无清单时警告、清单无条目/哈希不符硬失败，
   自测 release/test_install_checksum.sh file:// 夹具 7 项，
   test.yml 同挂）。
3. 检查器报 extra 的文件（cli-*.tgz、install.sh、
   *.debug 等 dist 副产物）默认只报告不拦；确认它们
   不该进 Release，或用 --strict 让 extra 也变红。
4. 五平台同步（仅当符合用户规则并经用户拍板）：在发布
   commit 上分别 dispatch macos.yml / windows.yml /
   android.yml（或靠 main push 触发），等全部腿绿——
   特别盯 macos-15 排队取消（194 教训：腿被取消时
   workflow 仍可能显示部分成功）；确认 lite-split
   分支已合并发布 commit；收割全部 artifact 改名后
   跑第 2 步 five-platform 门，全绿才上传。
5. 检查器自测：`bash release/test_check_release_assets.sh`
   （fixture 覆盖：linux-x64 完整集通过、五平台缺
   darwin-arm64 full 变红并点名、缺 checksum 条目变红、
   extra 报告/--strict 变红、清单文件输入、真实
   0.1.194/0.1.204 资产清单回归、make_checksums 生成/
   幂等/空目录拒绝、资产替换后哈希不符变红点名；
   test.yml 已挂此自测）。harvest 自测
   `bash release/test_harvest_assets.sh`（17 项：gh 下载
   形状收割+门禁端到端、五平台混合前缀规范化、重复槽位/
   旧插件/未知包/错扩展名变红且无半成品、缺槽位点名、
   输出目录非空拒绝、空输入拒绝；test.yml 同挂）。
