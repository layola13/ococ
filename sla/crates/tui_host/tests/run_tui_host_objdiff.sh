#!/usr/bin/env bash
# tui_host differential: oracle double-run + dump-sa + native leg.
# User order (relay 85384): run-file full compare disabled; all
# validation is native dump-sa -> build-asm -> as/ld -> run,
# delivery notes native. WIP until xiaomao/bear serial rerun.
set -u
REPO_ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
CRATE="$REPO_ROOT/sla/crates/tui_host"
EVIDENCE="${EVIDENCE:-$HOME/workspace/v_extends/ococ-p2/tui-host}"
HOME_TC="$HOME/workspace/toolchain/root/usr"
OCAMLC="${OCAMLC:-$HOME_TC/bin/ocamlc.opt}"
OCAMLRUN="${OCAMLRUN:-$HOME_TC/bin/ocamlrun}"
TEST_SLA="${TEST_SLA:-$HOME/workspace/ocaml-sci-merge/_build/default/test/test_sla.exe}"
SA="${SA:-$HOME/workspace/ocaml-sci-merge/_build/default/bin/main.exe}"
export OCAMLLIB="${OCAMLLIB:-$HOME_TC/lib/ocaml}"
export CAML_LD_LIBRARY_PATH="${CAML_LD_LIBRARY_PATH:-$OCAMLLIB/stublibs:$OCAMLLIB}"
export SA_STD_PATH="${SA_STD_PATH:-$HOME/workspace/sci_local}"
mkdir -p "$EVIDENCE"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
step() { echo "[$(date +%T)] $1"; }
step "build oracle"
timeout 120 "$OCAMLC" -o "$WORK/oracle" "$CRATE/tests/tui_host_oracle.ml" \
  > "$EVIDENCE/oracle_build.log" 2>&1 || { echo "ORACLE BUILD FAILED"; tail -20 "$EVIDENCE/oracle_build.log"; exit 1; }
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle1.txt" 2> "$EVIDENCE/oracle_err.log" || exit 1
timeout 120 "$OCAMLRUN" "$WORK/oracle" > "$EVIDENCE/oracle2.txt" 2>> "$EVIDENCE/oracle_err.log" || exit 1
cmp "$EVIDENCE/oracle1.txt" "$EVIDENCE/oracle2.txt" || { echo "ORACLE DOUBLE-RUN DIFF"; exit 1; }
step "oracle lines: $(wc -l < "$EVIDENCE/oracle1.txt") double-run identical"
if [ "${ORACLE_ONLY:-0}" = "1" ]; then echo "ORACLE_ONLY stop (WIP)"; exit 0; fi
step "dump-sa"
timeout 300 "$TEST_SLA" --dump-sa "$CRATE/tests/tui_host_harness.sla" \
  > "$WORK/unit.sa" 2> "$EVIDENCE/dump.err" \
  || { echo "DUMP FAILED"; tail -20 "$EVIDENCE/dump.err"; exit 1; }
cp "$WORK/unit.sa" "$EVIDENCE/unit.sa"
step "dump-sa lines: $(wc -l < "$WORK/unit.sa")"
step "native build-asm (SA_NO_INLINE=1) + as/ld + run"
(ulimit -s unlimited; SA_NO_INLINE=1 timeout 600 "$SA" --fn-size-error 5000 build-asm "$WORK/unit.sa" -o "$WORK/unit.s") \
  > "$EVIDENCE/buildasm.log" 2>&1 \
  || { echo "BUILD-ASM FAILED"; tail -20 "$EVIDENCE/buildasm.log"; exit 1; }
timeout 300 as "$WORK/unit.s" -o "$WORK/unit.o" \
  > "$EVIDENCE/as.log" 2>&1 \
  || { echo "AS FAILED"; tail -20 "$EVIDENCE/as.log"; exit 1; }
timeout 120 ld "$WORK/unit.o" -o "$WORK/unit" -lc -lm -lpthread \
  --dynamic-linker /lib64/ld-linux-x86-64.so.2 \
  > "$EVIDENCE/ld.log" 2>&1 \
  || { echo "LD FAILED"; tail -20 "$EVIDENCE/ld.log"; exit 1; }
# Segmented native (TUI46-TUI129 dialogusagewire): whole-harness heap arena (256 MiB static) exhausts;
# run base + pxcache + fuzzydbg + evmp + loccmd + fmtfs + oauthpkg + livecfg + provcfg + cfgauth + discws + refcache + ximgturn..ximgturnp + toolreq + driveloop + keyedit + histwire + fuzzywire + argvwire + optwire + visualrow + settlewire + paintwire + capswire + themewire + mousewire + selwire + scrollwire + toastwire + manualwire + multiclickwire + themediscwire + builtinwire + v2wire + widewire + graphewire + editwire + undowire + legacywire + altwire + ctrlshiftwire + acmovewire + visualwire + fnkeywire + x10wire + urxvt + altctrlwire + keypadwire + shiftabwire + ctrltabwire + alttabwire + unreadwire + tabselectwire + reopenwire + tabhistwire + leaderwire + variantwire + modelcyclewire + scrollkeywire + homeendwire + palettewire/palettewire2 + openmenuwire/openmenuwire2 + bgwire/bgwire2 + pastewire/pastewire2 + dialognavwire/dialognavwire2 + dialogfilterwire/dialogfilterwire2 + dialoggrapheme/dialoggrapheme2 + dialogfuzzywire/dialogfuzzywire2 + dialogaccentwire/dialogaccentwire2 + dialoggroupwire/dialoggroupwire2 + dialogfieldwire/dialogfieldwire2 + dialogstatewire_0/dialogstatewire_1/dialogstatewire_2/dialogstatewire_3/dialogstatewire_4/dialogstatewire_5/dialogstatewire_6/dialogstatewire_7 + dialogskipwirea/dialogskipwireb/dialogskipwire2a/dialogskipwire2b/dialogskipwire3a/dialogskipwire3b/dialogskipwire4 + dialogorderwirea/dialogorderwireb/dialogorderwire2a/dialogorderwire2b/dialogorderwire3a/dialogorderwire3b/dialogorderwire4 + dialogthresholdwirea/dialogthresholdwireb/dialogthresholdwire2a/dialogthresholdwire2b/dialogthresholdwire3a/dialogthresholdwire3b/dialogthresholdwire4a/dialogthresholdwire4b/dialogthresholdwire5a/dialogthresholdwire5b/dialogthresholdwire6a/dialogthresholdwire6b/dialogthresholdwire7a/dialogthresholdwire7b/dialogthresholdwire8a/dialogthresholdwire8b + dialogmodelwirea/dialogmodelwireb/dialogmodelwire2a/dialogmodelwire2b/dialogmodelwire3a/dialogmodelwire3b/dialogmodelwire4a/dialogmodelwire4b/dialogmodelwire5a/dialogmodelwire5b/dialogmodelwire6a/dialogmodelwire6b/dialogmodelwire7a/dialogmodelwire7b/dialogmodelwire8a/dialogmodelwire8b + dialogkindwirea/dialogkindwireb/dialogkindwire2a/dialogkindwire2b/dialogkindwire3a/dialogkindwire3b/dialogkindwire4a/dialogkindwire4b/dialogkindwire5a/dialogkindwire5b/dialogkindwire6a/dialogkindwire6b/dialogkindwire7a/dialogkindwire7b/dialogkindwire8a/dialogkindwire8b + dialogfooterwirea/dialogfooterwireb/dialogfooterwire2a/dialogfooterwire2b/dialogfooterwire3a/dialogfooterwire3b/dialogfooterwire4a/dialogfooterwire4b/dialogfooterwire5a/dialogfooterwire5b/dialogfooterwire6a/dialogfooterwire6b/dialogfooterwire7a/dialogfooterwire7b/dialogfooterwire8a/dialogfooterwire8b + dialogmodelorderwirea/dialogmodelorderwireb/dialogmodelorderwire2a/dialogmodelorderwire2b/dialogmodelorderwire3a/dialogmodelorderwire3b/dialogmodelorderwire4a/dialogmodelorderwire4b/dialogmodelorderwire5a/dialogmodelorderwire5b/dialogmodelorderwire6a/dialogmodelorderwire6b/dialogmodelorderwire7a/dialogmodelorderwire7b/dialogmodelorderwire8a/dialogmodelorderwire8b + dialogpalettewirea/dialogpalettewireb/dialogpalettewire2a/dialogpalettewire2b/dialogpalettewire3a/dialogpalettewire3b/dialogpalettewire4a/dialogpalettewire4b/dialogpalettewire5a/dialogpalettewire5b/dialogpalettewire6a/dialogpalettewire6b/dialogpalettewire7a/dialogpalettewire7b/dialogpalettewire8a/dialogpalettewire8b + dialogpluginwirea/dialogpluginwireb/dialogpluginwire2a/dialogpluginwire2b/dialogpluginwire3a/dialogpluginwire3b/dialogpluginwire4a/dialogpluginwire4b/dialogpluginwire5a/dialogpluginwire5b/dialogpluginwire6a/dialogpluginwire6b/dialogpluginwire7a/dialogpluginwire7b/dialogpluginwire8a/dialogpluginwire8b + dialogthemewirea/dialogthemewireb/dialogthemewire2a/dialogthemewire2b/dialogthemewire3a/dialogthemewire3b/dialogthemewire4a/dialogthemewire4b/dialogthemewire5a/dialogthemewire5b/dialogthemewire6a/dialogthemewire6b/dialogthemewire7a/dialogthemewire7b/dialogthemewire8a/dialogthemewire8b + dialogvariantwirea/dialogvariantwireb/dialogvariantwire2a/dialogvariantwire2b/dialogvariantwire3a/dialogvariantwire3b/dialogvariantwire4a/dialogvariantwire4b/dialogvariantwire5a/dialogvariantwire5b/dialogvariantwire6a/dialogvariantwire6b/dialogvariantwire7a/dialogvariantwire7b/dialogvariantwire8a/dialogvariantwire8b + dialogmcpwirea/dialogmcpwireb/dialogmcpwire2a/dialogmcpwire2b/dialogmcpwire3a/dialogmcpwire3b/dialogmcpwire4a/dialogmcpwire4b/dialogmcpwire5a/dialogmcpwire5b/dialogmcpwire6a/dialogmcpwire6b/dialogmcpwire7a/dialogmcpwire7b/dialogmcpwire8a/dialogmcpwire8b + dialogskillwirea/dialogskillwireb/dialogskillwire2a/dialogskillwire2b/dialogskillwire3a/dialogskillwire3b/dialogskillwire4a/dialogskillwire4b/dialogskillwire5a/dialogskillwire5b/dialogskillwire6a/dialogskillwire6b/dialogskillwire7a/dialogskillwire7b/dialogskillwire8a/dialogskillwire8b + dialogusagewirea/dialogusagewireb/dialogusagewire2a/dialogusagewire2b/dialogusagewire3a/dialogusagewire3b/dialogusagewire4a/dialogusagewire4b/dialogusagewire5a/dialogusagewire5b/dialogusagewire6a/dialogusagewire6b/dialogusagewire7a/dialogusagewire7b/dialogusagewire8a/dialogusagewire8b segments and concatenate in oracle order.
TH_SEGMENT=base timeout 120 "$WORK/unit" > "$EVIDENCE/native_base.txt" 2> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (base)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=pxcache timeout 120 "$WORK/unit" > "$EVIDENCE/native_pxcache.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (pxcache)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=fuzzydbg timeout 120 "$WORK/unit" > "$EVIDENCE/native_fuzzydbg.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (fuzzydbg)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=evmp timeout 120 "$WORK/unit" > "$EVIDENCE/native_evmp.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (evmp)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=loccmd timeout 120 "$WORK/unit" > "$EVIDENCE/native_loccmd.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (loccmd)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=fmtfs timeout 120 "$WORK/unit" > "$EVIDENCE/native_fmtfs.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (fmtfs)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=oauthpkg timeout 120 "$WORK/unit" > "$EVIDENCE/native_oauthpkg.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (oauthpkg)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=livecfg timeout 120 "$WORK/unit" > "$EVIDENCE/native_livecfg.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (livecfg)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=provcfg timeout 120 "$WORK/unit" > "$EVIDENCE/native_provcfg.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (provcfg)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=cfgauth timeout 120 "$WORK/unit" > "$EVIDENCE/native_cfgauth.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (cfgauth)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=discws timeout 120 "$WORK/unit" > "$EVIDENCE/native_discws.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (discws)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=refcache timeout 120 "$WORK/unit" > "$EVIDENCE/native_refcache.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (refcache)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ximgturn timeout 120 "$WORK/unit" > "$EVIDENCE/native_ximgturn.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ximgturn)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ximgturnb timeout 120 "$WORK/unit" > "$EVIDENCE/native_ximgturnb.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ximgturnb)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ximgturnc timeout 120 "$WORK/unit" > "$EVIDENCE/native_ximgturnc.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ximgturnc)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ximgturnd timeout 120 "$WORK/unit" > "$EVIDENCE/native_ximgturnd.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ximgturnd)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ximgturne timeout 120 "$WORK/unit" > "$EVIDENCE/native_ximgturne.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ximgturne)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ximgturnf timeout 120 "$WORK/unit" > "$EVIDENCE/native_ximgturnf.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ximgturnf)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ximgturng timeout 120 "$WORK/unit" > "$EVIDENCE/native_ximgturng.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ximgturng)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ximgturnh timeout 120 "$WORK/unit" > "$EVIDENCE/native_ximgturnh.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ximgturnh)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ximgturni timeout 120 "$WORK/unit" > "$EVIDENCE/native_ximgturni.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ximgturni)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ximgturnj timeout 120 "$WORK/unit" > "$EVIDENCE/native_ximgturnj.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ximgturnj)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ximgturnk timeout 120 "$WORK/unit" > "$EVIDENCE/native_ximgturnk.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ximgturnk)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ximgturnl timeout 120 "$WORK/unit" > "$EVIDENCE/native_ximgturnl.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ximgturnl)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ximgturnm timeout 120 "$WORK/unit" > "$EVIDENCE/native_ximgturnm.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ximgturnm)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ximgturnn timeout 120 "$WORK/unit" > "$EVIDENCE/native_ximgturnn.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ximgturnn)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ximgturno timeout 120 "$WORK/unit" > "$EVIDENCE/native_ximgturno.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ximgturno)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ximgturnp timeout 120 "$WORK/unit" > "$EVIDENCE/native_ximgturnp.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ximgturnp)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=toolreq timeout 120 "$WORK/unit" > "$EVIDENCE/native_toolreq.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (toolreq)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=driveloop timeout 120 "$WORK/unit" > "$EVIDENCE/native_driveloop.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (driveloop)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=keyedit timeout 120 "$WORK/unit" > "$EVIDENCE/native_keyedit.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (keyedit)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=histwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_histwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (histwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=fuzzywire timeout 120 "$WORK/unit" > "$EVIDENCE/native_fuzzywire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (fuzzywire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=argvwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_argvwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (argvwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=optwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_optwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (optwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=visualrow timeout 120 "$WORK/unit" > "$EVIDENCE/native_visualrow.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (visualrow)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=settlewire timeout 120 "$WORK/unit" > "$EVIDENCE/native_settlewire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (settlewire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=paintwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_paintwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (paintwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=capswire timeout 120 "$WORK/unit" > "$EVIDENCE/native_capswire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (capswire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=themewire timeout 120 "$WORK/unit" > "$EVIDENCE/native_themewire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (themewire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=mousewire timeout 120 "$WORK/unit" > "$EVIDENCE/native_mousewire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (mousewire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=selwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_selwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (selwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=scrollwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_scrollwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (scrollwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=toastwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_toastwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (toastwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=manualwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_manualwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (manualwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=multiclickwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_multiclickwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (multiclickwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=themediscwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_themediscwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (themediscwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=builtinwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_builtinwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (builtinwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=v2wire timeout 120 "$WORK/unit" > "$EVIDENCE/native_v2wire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (v2wire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=widewire timeout 120 "$WORK/unit" > "$EVIDENCE/native_widewire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (widewire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=graphewire timeout 120 "$WORK/unit" > "$EVIDENCE/native_graphewire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (graphewire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=editwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_editwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (editwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=undowire timeout 120 "$WORK/unit" > "$EVIDENCE/native_undowire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (undowire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=legacywire timeout 120 "$WORK/unit" > "$EVIDENCE/native_legacywire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (legacywire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=altwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_altwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (altwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ctrlshiftwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_ctrlshiftwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ctrlshiftwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=acmovewire timeout 120 "$WORK/unit" > "$EVIDENCE/native_acmovewire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (acmovewire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=visualwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_visualwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (visualwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=fnkeywire timeout 120 "$WORK/unit" > "$EVIDENCE/native_fnkeywire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (fnkeywire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=x10wire timeout 120 "$WORK/unit" > "$EVIDENCE/native_x10wire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (x10wire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=urxvt timeout 120 "$WORK/unit" > "$EVIDENCE/native_urxvt.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (urxvt)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=altctrlwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_altctrlwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (altctrlwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=keypadwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_keypadwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (keypadwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=shiftabwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_shiftabwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (shiftabwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=ctrltabwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_ctrltabwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (ctrltabwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=alttabwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_alttabwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (alttabwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=unreadwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_unreadwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (unreadwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=tabselectwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_tabselectwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (tabselectwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=reopenwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_reopenwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (reopenwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=tabhistwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_tabhistwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (tabhistwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=leaderwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_leaderwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (leaderwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=variantwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_variantwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (variantwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=modelcyclewire timeout 120 "$WORK/unit" > "$EVIDENCE/native_modelcyclewire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (modelcyclewire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=scrollkeywire timeout 120 "$WORK/unit" > "$EVIDENCE/native_scrollkeywire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (scrollkeywire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=homeendwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_homeendwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (homeendwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=palettewire timeout 120 "$WORK/unit" > "$EVIDENCE/native_palettewire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (palettewire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=palettewire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_palettewire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (palettewire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=openmenuwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_openmenuwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (openmenuwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=openmenuwire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_openmenuwire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (openmenuwire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=bgwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_bgwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (bgwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=bgwire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_bgwire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (bgwire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=pastewire timeout 120 "$WORK/unit" > "$EVIDENCE/native_pastewire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (pastewire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=pastewire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_pastewire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (pastewire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialognavwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialognavwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialognavwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialognavwire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialognavwire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialognavwire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfilterwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfilterwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfilterwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfilterwire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfilterwire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfilterwire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialoggrapheme timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialoggrapheme.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialoggrapheme)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialoggrapheme2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialoggrapheme2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialoggrapheme2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfuzzywire timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfuzzywire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfuzzywire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfuzzywire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfuzzywire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfuzzywire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogaccentwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogaccentwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogaccentwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogaccentwire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogaccentwire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogaccentwire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialoggroupwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialoggroupwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialoggroupwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialoggroupwire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialoggroupwire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialoggroupwire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfieldwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfieldwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfieldwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfieldwire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfieldwire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfieldwire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogstatewire_0 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogstatewire_0.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogstatewire_0)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogstatewire_1 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogstatewire_1.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogstatewire_1)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogstatewire_2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogstatewire_2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogstatewire_2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogstatewire_3 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogstatewire_3.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogstatewire_3)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogstatewire_4 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogstatewire_4.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogstatewire_4)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogstatewire_5 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogstatewire_5.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogstatewire_5)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogstatewire_6 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogstatewire_6.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogstatewire_6)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogstatewire_7 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogstatewire_7.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogstatewire_7)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskipwirea timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskipwirea.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskipwirea)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskipwireb timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskipwireb.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskipwireb)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskipwire2a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskipwire2a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskipwire2a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskipwire2b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskipwire2b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskipwire2b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskipwire3a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskipwire3a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskipwire3a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskipwire3b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskipwire3b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskipwire3b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskipwire4a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskipwire4a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskipwire4a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskipwire4b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskipwire4b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskipwire4b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogorderwirea timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogorderwirea.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogorderwirea)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogorderwireb timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogorderwireb.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogorderwireb)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogorderwire2a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogorderwire2a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogorderwire2a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogorderwire2b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogorderwire2b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogorderwire2b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogorderwire3a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogorderwire3a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogorderwire3a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogorderwire3b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogorderwire3b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogorderwire3b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogorderwire4a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogorderwire4a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogorderwire4a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogorderwire4b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogorderwire4b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogorderwire4b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwirea timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwirea.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwirea)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwireb timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwireb.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwireb)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire2a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire2a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire2a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire2b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire2b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire2b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire3a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire3a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire3a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire3b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire3b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire3b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire4a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire4a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire4a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire4b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire4b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire4b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire5a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire5a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire5a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire5b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire5b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire5b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire6a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire6a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire6a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire6b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire6b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire6b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire7a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire7a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire7a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire7b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire7b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire7b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire8a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire8a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire8a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire8b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire8b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire8b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwirea timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwirea.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwirea)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwireb timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwireb.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwireb)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire2a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire2a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire2a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire2b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire2b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire2b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire3a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire3a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire3a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire3b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire3b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire3b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire4a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire4a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire4a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire4b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire4b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire4b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire5a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire5a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire5a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire5b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire5b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire5b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire6a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire6a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire6a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire6b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire6b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire6b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire7a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire7a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire7a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire7b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire7b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire7b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire8a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire8a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire8a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire8b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire8b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire8b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwirea timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwirea.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwirea)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwireb timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwireb.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwireb)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire2a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire2a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire2a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire2b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire2b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire2b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire3a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire3a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire3a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire3b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire3b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire3b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire4a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire4a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire4a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire4b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire4b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire4b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire5a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire5a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire5a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire5b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire5b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire5b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire6a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire6a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire6a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire6b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire6b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire6b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire7a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire7a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire7a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire7b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire7b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire7b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire8a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire8a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire8a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire8b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire8b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire8b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwirea timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwirea.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwirea)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwireb timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwireb.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwireb)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire2a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire2a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire2a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire2b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire2b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire2b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire3a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire3a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire3a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire3b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire3b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire3b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire4a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire4a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire4a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire4b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire4b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire4b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire5a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire5a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire5a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire5b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire5b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire5b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire6a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire6a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire6a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire6b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire6b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire6b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire7a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire7a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire7a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire7b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire7b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire7b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire8a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire8a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire8a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire8b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire8b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire8b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwirea timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwirea.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwirea)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwireb timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwireb.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwireb)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire2a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire2a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire2a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire2b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire2b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire2b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire3a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire3a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire3a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire3b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire3b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire3b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire4a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire4a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire4a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire4b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire4b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire4b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire5a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire5a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire5a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire5b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire5b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire5b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire6a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire6a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire6a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire6b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire6b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire6b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire7a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire7a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire7a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire7b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire7b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire7b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire8a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire8a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire8a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire8b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire8b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire8b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewirea timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewirea.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewirea)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewireb timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewireb.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewireb)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire2a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire2a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire2a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire2b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire2b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire2b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire3a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire3a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire3a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire3b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire3b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire3b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire4a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire4a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire4a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire4b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire4b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire4b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire5a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire5a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire5a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire5b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire5b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire5b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire6a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire6a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire6a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire6b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire6b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire6b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire7a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire7a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire7a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire7b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire7b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire7b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire8a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire8a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire8a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire8b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire8b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire8b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwirea timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwirea.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwirea)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwireb timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwireb.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwireb)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwire2a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwire2a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwire2a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwire2b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwire2b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwire2b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwire3a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwire3a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwire3a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwire3b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwire3b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwire3b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwire4a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwire4a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwire4a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwire4b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwire4b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwire4b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwire5a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwire5a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwire5a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwire5b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwire5b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwire5b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwire6a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwire6a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwire6a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwire6b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwire6b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwire6b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwire7a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwire7a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwire7a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwire7b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwire7b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwire7b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwire8a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwire8a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwire8a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwire8b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwire8b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwire8b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthemewirea timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewirea.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewirea)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthemewireb timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewireb.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewireb)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthemewire2a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewire2a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewire2a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthemewire2b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewire2b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewire2b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthemewire3a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewire3a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewire3a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthemewire3b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewire3b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewire3b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthemewire4a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewire4a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewire4a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthemewire4b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewire4b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewire4b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthemewire5a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewire5a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewire5a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthemewire5b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewire5b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewire5b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthemewire6a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewire6a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewire6a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthemewire6b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewire6b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewire6b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthemewire7a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewire7a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewire7a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthemewire7b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewire7b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewire7b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthemewire8a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewire8a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewire8a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthemewire8b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewire8b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewire8b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogvariantwirea timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwirea.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwirea)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogvariantwireb timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwireb.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwireb)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogvariantwire2a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwire2a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwire2a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogvariantwire2b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwire2b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwire2b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogvariantwire3a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwire3a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwire3a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogvariantwire3b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwire3b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwire3b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogvariantwire4a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwire4a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwire4a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogvariantwire4b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwire4b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwire4b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogvariantwire5a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwire5a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwire5a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogvariantwire5b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwire5b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwire5b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogvariantwire6a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwire6a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwire6a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogvariantwire6b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwire6b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwire6b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogvariantwire7a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwire7a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwire7a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogvariantwire7b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwire7b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwire7b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogvariantwire8a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwire8a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwire8a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogvariantwire8b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwire8b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwire8b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmcpwirea timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmcpwirea.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmcpwirea)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmcpwireb timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmcpwireb.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmcpwireb)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmcpwire2a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmcpwire2a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmcpwire2a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmcpwire2b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmcpwire2b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmcpwire2b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmcpwire3a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmcpwire3a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmcpwire3a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmcpwire3b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmcpwire3b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmcpwire3b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmcpwire4a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmcpwire4a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmcpwire4a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmcpwire4b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmcpwire4b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmcpwire4b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmcpwire5a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmcpwire5a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmcpwire5a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmcpwire5b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmcpwire5b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmcpwire5b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmcpwire6a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmcpwire6a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmcpwire6a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmcpwire6b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmcpwire6b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmcpwire6b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmcpwire7a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmcpwire7a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmcpwire7a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmcpwire7b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmcpwire7b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmcpwire7b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmcpwire8a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmcpwire8a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmcpwire8a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmcpwire8b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmcpwire8b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmcpwire8b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskillwirea timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskillwirea.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskillwirea)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskillwireb timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskillwireb.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskillwireb)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskillwire2a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskillwire2a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskillwire2a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskillwire2b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskillwire2b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskillwire2b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskillwire3a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskillwire3a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskillwire3a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskillwire3b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskillwire3b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskillwire3b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskillwire4a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskillwire4a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskillwire4a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskillwire4b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskillwire4b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskillwire4b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskillwire5a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskillwire5a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskillwire5a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskillwire5b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskillwire5b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskillwire5b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskillwire6a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskillwire6a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskillwire6a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskillwire6b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskillwire6b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskillwire6b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskillwire7a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskillwire7a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskillwire7a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskillwire7b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskillwire7b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskillwire7b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskillwire8a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskillwire8a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskillwire8a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskillwire8b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskillwire8b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskillwire8b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogusagewirea timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogusagewirea.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogusagewirea)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogusagewireb timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogusagewireb.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogusagewireb)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogusagewire2a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogusagewire2a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogusagewire2a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogusagewire2b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogusagewire2b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogusagewire2b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogusagewire3a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogusagewire3a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogusagewire3a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogusagewire3b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogusagewire3b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogusagewire3b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogusagewire4a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogusagewire4a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogusagewire4a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogusagewire4b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogusagewire4b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogusagewire4b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogusagewire5a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogusagewire5a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogusagewire5a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogusagewire5b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogusagewire5b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogusagewire5b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogusagewire6a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogusagewire6a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogusagewire6a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogusagewire6b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogusagewire6b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogusagewire6b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogusagewire7a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogusagewire7a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogusagewire7a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogusagewire7b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogusagewire7b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogusagewire7b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogusagewire8a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogusagewire8a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogusagewire8a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogusagewire8b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogusagewire8b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogusagewire8b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
cat "$EVIDENCE/native_base.txt" "$EVIDENCE/native_pxcache.txt" "$EVIDENCE/native_fuzzydbg.txt" "$EVIDENCE/native_evmp.txt" "$EVIDENCE/native_loccmd.txt" "$EVIDENCE/native_fmtfs.txt" "$EVIDENCE/native_oauthpkg.txt" "$EVIDENCE/native_livecfg.txt" "$EVIDENCE/native_provcfg.txt" "$EVIDENCE/native_cfgauth.txt" "$EVIDENCE/native_discws.txt" "$EVIDENCE/native_refcache.txt" "$EVIDENCE/native_ximgturn.txt" "$EVIDENCE/native_ximgturnb.txt" "$EVIDENCE/native_ximgturnc.txt" "$EVIDENCE/native_ximgturnd.txt" "$EVIDENCE/native_ximgturne.txt" "$EVIDENCE/native_ximgturnf.txt" "$EVIDENCE/native_ximgturng.txt" "$EVIDENCE/native_ximgturnh.txt" "$EVIDENCE/native_ximgturni.txt" "$EVIDENCE/native_ximgturnj.txt" "$EVIDENCE/native_ximgturnk.txt" "$EVIDENCE/native_ximgturnl.txt" "$EVIDENCE/native_ximgturnm.txt" "$EVIDENCE/native_ximgturnn.txt" "$EVIDENCE/native_ximgturno.txt" "$EVIDENCE/native_ximgturnp.txt" "$EVIDENCE/native_toolreq.txt" "$EVIDENCE/native_driveloop.txt" "$EVIDENCE/native_keyedit.txt" "$EVIDENCE/native_histwire.txt" "$EVIDENCE/native_fuzzywire.txt" "$EVIDENCE/native_argvwire.txt" "$EVIDENCE/native_optwire.txt" "$EVIDENCE/native_visualrow.txt" "$EVIDENCE/native_settlewire.txt" "$EVIDENCE/native_paintwire.txt" "$EVIDENCE/native_capswire.txt" "$EVIDENCE/native_themewire.txt" "$EVIDENCE/native_mousewire.txt" "$EVIDENCE/native_selwire.txt" "$EVIDENCE/native_scrollwire.txt" "$EVIDENCE/native_toastwire.txt" "$EVIDENCE/native_manualwire.txt" "$EVIDENCE/native_multiclickwire.txt" "$EVIDENCE/native_themediscwire.txt" "$EVIDENCE/native_builtinwire.txt" "$EVIDENCE/native_v2wire.txt" "$EVIDENCE/native_widewire.txt" "$EVIDENCE/native_graphewire.txt" "$EVIDENCE/native_editwire.txt" "$EVIDENCE/native_undowire.txt" "$EVIDENCE/native_legacywire.txt" "$EVIDENCE/native_altwire.txt" "$EVIDENCE/native_ctrlshiftwire.txt" "$EVIDENCE/native_acmovewire.txt" "$EVIDENCE/native_visualwire.txt" "$EVIDENCE/native_fnkeywire.txt" "$EVIDENCE/native_x10wire.txt" "$EVIDENCE/native_urxvt.txt" "$EVIDENCE/native_altctrlwire.txt" "$EVIDENCE/native_keypadwire.txt" "$EVIDENCE/native_shiftabwire.txt" "$EVIDENCE/native_ctrltabwire.txt" "$EVIDENCE/native_alttabwire.txt" "$EVIDENCE/native_unreadwire.txt" "$EVIDENCE/native_tabselectwire.txt" "$EVIDENCE/native_reopenwire.txt" "$EVIDENCE/native_tabhistwire.txt" "$EVIDENCE/native_leaderwire.txt" "$EVIDENCE/native_variantwire.txt" "$EVIDENCE/native_modelcyclewire.txt" "$EVIDENCE/native_scrollkeywire.txt" "$EVIDENCE/native_homeendwire.txt" "$EVIDENCE/native_palettewire.txt" "$EVIDENCE/native_palettewire2.txt" "$EVIDENCE/native_openmenuwire.txt" "$EVIDENCE/native_openmenuwire2.txt" "$EVIDENCE/native_bgwire.txt" "$EVIDENCE/native_bgwire2.txt" "$EVIDENCE/native_pastewire.txt" "$EVIDENCE/native_pastewire2.txt" "$EVIDENCE/native_dialognavwire.txt" "$EVIDENCE/native_dialognavwire2.txt" "$EVIDENCE/native_dialogfilterwire.txt" "$EVIDENCE/native_dialogfilterwire2.txt" "$EVIDENCE/native_dialoggrapheme.txt" "$EVIDENCE/native_dialoggrapheme2.txt" "$EVIDENCE/native_dialogfuzzywire.txt" "$EVIDENCE/native_dialogfuzzywire2.txt" "$EVIDENCE/native_dialogaccentwire.txt" "$EVIDENCE/native_dialogaccentwire2.txt" "$EVIDENCE/native_dialoggroupwire.txt" "$EVIDENCE/native_dialoggroupwire2.txt" "$EVIDENCE/native_dialogfieldwire.txt" "$EVIDENCE/native_dialogfieldwire2.txt" "$EVIDENCE/native_dialogstatewire_0.txt" "$EVIDENCE/native_dialogstatewire_1.txt" "$EVIDENCE/native_dialogstatewire_2.txt" "$EVIDENCE/native_dialogstatewire_3.txt" "$EVIDENCE/native_dialogstatewire_4.txt" "$EVIDENCE/native_dialogstatewire_5.txt" "$EVIDENCE/native_dialogstatewire_6.txt" "$EVIDENCE/native_dialogstatewire_7.txt" "$EVIDENCE/native_dialogskipwirea.txt" "$EVIDENCE/native_dialogskipwireb.txt" "$EVIDENCE/native_dialogskipwire2a.txt" "$EVIDENCE/native_dialogskipwire2b.txt" "$EVIDENCE/native_dialogskipwire3a.txt" "$EVIDENCE/native_dialogskipwire3b.txt" "$EVIDENCE/native_dialogskipwire4a.txt" "$EVIDENCE/native_dialogskipwire4b.txt" "$EVIDENCE/native_dialogorderwirea.txt" "$EVIDENCE/native_dialogorderwireb.txt" "$EVIDENCE/native_dialogorderwire2a.txt" "$EVIDENCE/native_dialogorderwire2b.txt" "$EVIDENCE/native_dialogorderwire3a.txt" "$EVIDENCE/native_dialogorderwire3b.txt" "$EVIDENCE/native_dialogorderwire4a.txt" "$EVIDENCE/native_dialogorderwire4b.txt" "$EVIDENCE/native_dialogthresholdwirea.txt" "$EVIDENCE/native_dialogthresholdwireb.txt" "$EVIDENCE/native_dialogthresholdwire2a.txt" "$EVIDENCE/native_dialogthresholdwire2b.txt" "$EVIDENCE/native_dialogthresholdwire3a.txt" "$EVIDENCE/native_dialogthresholdwire3b.txt" "$EVIDENCE/native_dialogthresholdwire4a.txt" "$EVIDENCE/native_dialogthresholdwire4b.txt" "$EVIDENCE/native_dialogthresholdwire5a.txt" "$EVIDENCE/native_dialogthresholdwire5b.txt" "$EVIDENCE/native_dialogthresholdwire6a.txt" "$EVIDENCE/native_dialogthresholdwire6b.txt" "$EVIDENCE/native_dialogthresholdwire7a.txt" "$EVIDENCE/native_dialogthresholdwire7b.txt" "$EVIDENCE/native_dialogthresholdwire8a.txt" "$EVIDENCE/native_dialogthresholdwire8b.txt" "$EVIDENCE/native_dialogmodelwirea.txt" "$EVIDENCE/native_dialogmodelwireb.txt" "$EVIDENCE/native_dialogmodelwire2a.txt" "$EVIDENCE/native_dialogmodelwire2b.txt" "$EVIDENCE/native_dialogmodelwire3a.txt" "$EVIDENCE/native_dialogmodelwire3b.txt" "$EVIDENCE/native_dialogmodelwire4a.txt" "$EVIDENCE/native_dialogmodelwire4b.txt" "$EVIDENCE/native_dialogmodelwire5a.txt" "$EVIDENCE/native_dialogmodelwire5b.txt" "$EVIDENCE/native_dialogmodelwire6a.txt" "$EVIDENCE/native_dialogmodelwire6b.txt" "$EVIDENCE/native_dialogmodelwire7a.txt" "$EVIDENCE/native_dialogmodelwire7b.txt" "$EVIDENCE/native_dialogmodelwire8a.txt" "$EVIDENCE/native_dialogmodelwire8b.txt" "$EVIDENCE/native_dialogkindwirea.txt" "$EVIDENCE/native_dialogkindwireb.txt" "$EVIDENCE/native_dialogkindwire2a.txt" "$EVIDENCE/native_dialogkindwire2b.txt" "$EVIDENCE/native_dialogkindwire3a.txt" "$EVIDENCE/native_dialogkindwire3b.txt" "$EVIDENCE/native_dialogkindwire4a.txt" "$EVIDENCE/native_dialogkindwire4b.txt" "$EVIDENCE/native_dialogkindwire5a.txt" "$EVIDENCE/native_dialogkindwire5b.txt" "$EVIDENCE/native_dialogkindwire6a.txt" "$EVIDENCE/native_dialogkindwire6b.txt" "$EVIDENCE/native_dialogkindwire7a.txt" "$EVIDENCE/native_dialogkindwire7b.txt" "$EVIDENCE/native_dialogkindwire8a.txt" "$EVIDENCE/native_dialogkindwire8b.txt" "$EVIDENCE/native_dialogfooterwirea.txt" "$EVIDENCE/native_dialogfooterwireb.txt" "$EVIDENCE/native_dialogfooterwire2a.txt" "$EVIDENCE/native_dialogfooterwire2b.txt" "$EVIDENCE/native_dialogfooterwire3a.txt" "$EVIDENCE/native_dialogfooterwire3b.txt" "$EVIDENCE/native_dialogfooterwire4a.txt" "$EVIDENCE/native_dialogfooterwire4b.txt" "$EVIDENCE/native_dialogfooterwire5a.txt" "$EVIDENCE/native_dialogfooterwire5b.txt" "$EVIDENCE/native_dialogfooterwire6a.txt" "$EVIDENCE/native_dialogfooterwire6b.txt" "$EVIDENCE/native_dialogfooterwire7a.txt" "$EVIDENCE/native_dialogfooterwire7b.txt" "$EVIDENCE/native_dialogfooterwire8a.txt" "$EVIDENCE/native_dialogfooterwire8b.txt" "$EVIDENCE/native_dialogmodelorderwirea.txt" "$EVIDENCE/native_dialogmodelorderwireb.txt" "$EVIDENCE/native_dialogmodelorderwire2a.txt" "$EVIDENCE/native_dialogmodelorderwire2b.txt" "$EVIDENCE/native_dialogmodelorderwire3a.txt" "$EVIDENCE/native_dialogmodelorderwire3b.txt" "$EVIDENCE/native_dialogmodelorderwire4a.txt" "$EVIDENCE/native_dialogmodelorderwire4b.txt" "$EVIDENCE/native_dialogmodelorderwire5a.txt" "$EVIDENCE/native_dialogmodelorderwire5b.txt" "$EVIDENCE/native_dialogmodelorderwire6a.txt" "$EVIDENCE/native_dialogmodelorderwire6b.txt" "$EVIDENCE/native_dialogmodelorderwire7a.txt" "$EVIDENCE/native_dialogmodelorderwire7b.txt" "$EVIDENCE/native_dialogmodelorderwire8a.txt" "$EVIDENCE/native_dialogmodelorderwire8b.txt" "$EVIDENCE/native_dialogpalettewirea.txt" "$EVIDENCE/native_dialogpalettewireb.txt" "$EVIDENCE/native_dialogpalettewire2a.txt" "$EVIDENCE/native_dialogpalettewire2b.txt" "$EVIDENCE/native_dialogpalettewire3a.txt" "$EVIDENCE/native_dialogpalettewire3b.txt" "$EVIDENCE/native_dialogpalettewire4a.txt" "$EVIDENCE/native_dialogpalettewire4b.txt" "$EVIDENCE/native_dialogpalettewire5a.txt" "$EVIDENCE/native_dialogpalettewire5b.txt" "$EVIDENCE/native_dialogpalettewire6a.txt" "$EVIDENCE/native_dialogpalettewire6b.txt" "$EVIDENCE/native_dialogpalettewire7a.txt" "$EVIDENCE/native_dialogpalettewire7b.txt" "$EVIDENCE/native_dialogpalettewire8a.txt" "$EVIDENCE/native_dialogpalettewire8b.txt" "$EVIDENCE/native_dialogpluginwirea.txt" "$EVIDENCE/native_dialogpluginwireb.txt" "$EVIDENCE/native_dialogpluginwire2a.txt" "$EVIDENCE/native_dialogpluginwire2b.txt" "$EVIDENCE/native_dialogpluginwire3a.txt" "$EVIDENCE/native_dialogpluginwire3b.txt" "$EVIDENCE/native_dialogpluginwire4a.txt" "$EVIDENCE/native_dialogpluginwire4b.txt" "$EVIDENCE/native_dialogpluginwire5a.txt" "$EVIDENCE/native_dialogpluginwire5b.txt" "$EVIDENCE/native_dialogpluginwire6a.txt" "$EVIDENCE/native_dialogpluginwire6b.txt" "$EVIDENCE/native_dialogpluginwire7a.txt" "$EVIDENCE/native_dialogpluginwire7b.txt" "$EVIDENCE/native_dialogpluginwire8a.txt" "$EVIDENCE/native_dialogpluginwire8b.txt" "$EVIDENCE/native_dialogthemewirea.txt" "$EVIDENCE/native_dialogthemewireb.txt" "$EVIDENCE/native_dialogthemewire2a.txt" "$EVIDENCE/native_dialogthemewire2b.txt" "$EVIDENCE/native_dialogthemewire3a.txt" "$EVIDENCE/native_dialogthemewire3b.txt" "$EVIDENCE/native_dialogthemewire4a.txt" "$EVIDENCE/native_dialogthemewire4b.txt" "$EVIDENCE/native_dialogthemewire5a.txt" "$EVIDENCE/native_dialogthemewire5b.txt" "$EVIDENCE/native_dialogthemewire6a.txt" "$EVIDENCE/native_dialogthemewire6b.txt" "$EVIDENCE/native_dialogthemewire7a.txt" "$EVIDENCE/native_dialogthemewire7b.txt" "$EVIDENCE/native_dialogthemewire8a.txt" "$EVIDENCE/native_dialogthemewire8b.txt" "$EVIDENCE/native_dialogvariantwirea.txt" "$EVIDENCE/native_dialogvariantwireb.txt" "$EVIDENCE/native_dialogvariantwire2a.txt" "$EVIDENCE/native_dialogvariantwire2b.txt" "$EVIDENCE/native_dialogvariantwire3a.txt" "$EVIDENCE/native_dialogvariantwire3b.txt" "$EVIDENCE/native_dialogvariantwire4a.txt" "$EVIDENCE/native_dialogvariantwire4b.txt" "$EVIDENCE/native_dialogvariantwire5a.txt" "$EVIDENCE/native_dialogvariantwire5b.txt" "$EVIDENCE/native_dialogvariantwire6a.txt" "$EVIDENCE/native_dialogvariantwire6b.txt" "$EVIDENCE/native_dialogvariantwire7a.txt" "$EVIDENCE/native_dialogvariantwire7b.txt" "$EVIDENCE/native_dialogvariantwire8a.txt" "$EVIDENCE/native_dialogvariantwire8b.txt" "$EVIDENCE/native_dialogmcpwirea.txt" "$EVIDENCE/native_dialogmcpwireb.txt" "$EVIDENCE/native_dialogmcpwire2a.txt" "$EVIDENCE/native_dialogmcpwire2b.txt" "$EVIDENCE/native_dialogmcpwire3a.txt" "$EVIDENCE/native_dialogmcpwire3b.txt" "$EVIDENCE/native_dialogmcpwire4a.txt" "$EVIDENCE/native_dialogmcpwire4b.txt" "$EVIDENCE/native_dialogmcpwire5a.txt" "$EVIDENCE/native_dialogmcpwire5b.txt" "$EVIDENCE/native_dialogmcpwire6a.txt" "$EVIDENCE/native_dialogmcpwire6b.txt" "$EVIDENCE/native_dialogmcpwire7a.txt" "$EVIDENCE/native_dialogmcpwire7b.txt" "$EVIDENCE/native_dialogmcpwire8a.txt" "$EVIDENCE/native_dialogmcpwire8b.txt" "$EVIDENCE/native_dialogskillwirea.txt" "$EVIDENCE/native_dialogskillwireb.txt" "$EVIDENCE/native_dialogskillwire2a.txt" "$EVIDENCE/native_dialogskillwire2b.txt" "$EVIDENCE/native_dialogskillwire3a.txt" "$EVIDENCE/native_dialogskillwire3b.txt" "$EVIDENCE/native_dialogskillwire4a.txt" "$EVIDENCE/native_dialogskillwire4b.txt" "$EVIDENCE/native_dialogskillwire5a.txt" "$EVIDENCE/native_dialogskillwire5b.txt" "$EVIDENCE/native_dialogskillwire6a.txt" "$EVIDENCE/native_dialogskillwire6b.txt" "$EVIDENCE/native_dialogskillwire7a.txt" "$EVIDENCE/native_dialogskillwire7b.txt" "$EVIDENCE/native_dialogskillwire8a.txt" "$EVIDENCE/native_dialogskillwire8b.txt" "$EVIDENCE/native_dialogusagewirea.txt" "$EVIDENCE/native_dialogusagewireb.txt" "$EVIDENCE/native_dialogusagewire2a.txt" "$EVIDENCE/native_dialogusagewire2b.txt" "$EVIDENCE/native_dialogusagewire3a.txt" "$EVIDENCE/native_dialogusagewire3b.txt" "$EVIDENCE/native_dialogusagewire4a.txt" "$EVIDENCE/native_dialogusagewire4b.txt" "$EVIDENCE/native_dialogusagewire5a.txt" "$EVIDENCE/native_dialogusagewire5b.txt" "$EVIDENCE/native_dialogusagewire6a.txt" "$EVIDENCE/native_dialogusagewire6b.txt" "$EVIDENCE/native_dialogusagewire7a.txt" "$EVIDENCE/native_dialogusagewire7b.txt" "$EVIDENCE/native_dialogusagewire8a.txt" "$EVIDENCE/native_dialogusagewire8b.txt" > "$EVIDENCE/native.txt"
if cmp -s "$EVIDENCE/oracle1.txt" "$EVIDENCE/native.txt"; then
  step "native 0 diff vs oracle ($(wc -l < "$EVIDENCE/native.txt") lines)"
else
  diff "$EVIDENCE/oracle1.txt" "$EVIDENCE/native.txt" > "$EVIDENCE/native_diff.txt" || true
  echo "NATIVE DIFF (see native_diff.txt)"; head -20 "$EVIDENCE/native_diff.txt"; exit 1
fi
echo "native rc0 (WIP, pending xiaomao/bear serial rerun)"
exit 0
