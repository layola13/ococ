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
# Segmented native (TUI46-TUI126 dialogvariantwire): whole-harness heap arena (256 MiB static) exhausts;
# run base + pxcache + fuzzydbg + evmp + loccmd + fmtfs + oauthpkg + livecfg + provcfg + cfgauth + discws + refcache + ximgturn..ximgturnp + toolreq + driveloop + keyedit + histwire + fuzzywire + argvwire + optwire + visualrow + settlewire + paintwire + capswire + themewire + mousewire + selwire + scrollwire + toastwire + manualwire + multiclickwire + themediscwire + builtinwire + v2wire + widewire + graphewire + editwire + undowire + legacywire + altwire + ctrlshiftwire + acmovewire + visualwire + fnkeywire + x10wire + urxvt + altctrlwire + keypadwire + shiftabwire + ctrltabwire + alttabwire + unreadwire + tabselectwire + reopenwire + tabhistwire + leaderwire + variantwire + modelcyclewire + scrollkeywire + homeendwire + palettewire/palettewire2 + openmenuwire/openmenuwire2 + bgwire/bgwire2 + pastewire/pastewire2 + dialognavwire/dialognavwire2 + dialogfilterwire/dialogfilterwire2 + dialoggrapheme/dialoggrapheme2 + dialogfuzzywire/dialogfuzzywire2 + dialogaccentwire/dialogaccentwire2 + dialoggroupwire/dialoggroupwire2 + dialogfieldwire/dialogfieldwire2 + dialogstatewire_0/dialogstatewire_1/dialogstatewire_2/dialogstatewire_3/dialogstatewire_4/dialogstatewire_5/dialogstatewire_6/dialogstatewire_7 + dialogskipwire/dialogskipwire2/dialogskipwire3/dialogskipwire4 + dialogorderwire/dialogorderwire2/dialogorderwire3/dialogorderwire4 + dialogthresholdwire/dialogthresholdwire2/dialogthresholdwire3/dialogthresholdwire4/dialogthresholdwire5/dialogthresholdwire6/dialogthresholdwire7/dialogthresholdwire8 + dialogmodelwire/dialogmodelwire2/dialogmodelwire3/dialogmodelwire4/dialogmodelwire5/dialogmodelwire6/dialogmodelwire7/dialogmodelwire8 + dialogkindwire/dialogkindwire2/dialogkindwire3/dialogkindwire4/dialogkindwire5/dialogkindwire6/dialogkindwire7/dialogkindwire8 + dialogfooterwire/dialogfooterwire2/dialogfooterwire3/dialogfooterwire4/dialogfooterwire5/dialogfooterwire6/dialogfooterwire7/dialogfooterwire8 + dialogmodelorderwire/dialogmodelorderwire2/dialogmodelorderwire3/dialogmodelorderwire4/dialogmodelorderwire5/dialogmodelorderwire6/dialogmodelorderwire7/dialogmodelorderwire8 + dialogpalettewire/dialogpalettewire2/dialogpalettewire3/dialogpalettewire4a/dialogpalettewire4b/dialogpalettewire5/dialogpalettewire6/dialogpalettewire7/dialogpalettewire8 + dialogpluginwire/dialogpluginwire2/dialogpluginwire3a/dialogpluginwire3b/dialogpluginwire4a/dialogpluginwire4b/dialogpluginwire5a/dialogpluginwire5b/dialogpluginwire6a/dialogpluginwire6b/dialogpluginwire7a/dialogpluginwire7b/dialogpluginwire8a/dialogpluginwire8b + dialogthemewire/dialogthemewire2/dialogthemewire3a/dialogthemewire3b/dialogthemewire4a/dialogthemewire4b/dialogthemewire5a/dialogthemewire5b/dialogthemewire6a/dialogthemewire6b/dialogthemewire7a/dialogthemewire7b/dialogthemewire8a/dialogthemewire8b + dialogvariantwire/dialogvariantwire2/dialogvariantwire3a/dialogvariantwire3b/dialogvariantwire4a/dialogvariantwire4b/dialogvariantwire5a/dialogvariantwire5b/dialogvariantwire6a/dialogvariantwire6b/dialogvariantwire7a/dialogvariantwire7b/dialogvariantwire8a/dialogvariantwire8b segments and concatenate in oracle order.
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
TH_SEGMENT=dialogskipwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskipwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskipwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskipwire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskipwire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskipwire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskipwire3 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskipwire3.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskipwire3)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogskipwire4 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogskipwire4.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogskipwire4)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogorderwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogorderwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogorderwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogorderwire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogorderwire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogorderwire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogorderwire3 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogorderwire3.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogorderwire3)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogorderwire4 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogorderwire4.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogorderwire4)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire3 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire3.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire3)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire4 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire4.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire4)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire5 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire5.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire5)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire6 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire6.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire6)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire7 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire7.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire7)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthresholdwire8 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthresholdwire8.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthresholdwire8)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire3 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire3.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire3)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire4 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire4.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire4)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire5 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire5.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire5)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire6 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire6.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire6)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire7 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire7.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire7)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelwire8 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelwire8.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelwire8)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire3 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire3.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire3)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire4 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire4.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire4)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire5 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire5.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire5)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire6 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire6.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire6)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire7 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire7.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire7)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogkindwire8 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogkindwire8.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogkindwire8)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire3 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire3.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire3)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire4 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire4.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire4)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire5 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire5.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire5)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire6 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire6.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire6)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire7 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire7.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire7)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogfooterwire8 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogfooterwire8.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogfooterwire8)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire3 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire3.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire3)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire4 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire4.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire4)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire5 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire5.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire5)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire6 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire6.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire6)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire7 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire7.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire7)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogmodelorderwire8 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogmodelorderwire8.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogmodelorderwire8)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire3 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire3.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire3)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire4a timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire4a.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire4a)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire4b timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire4b.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire4b)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire5 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire5.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire5)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire6 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire6.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire6)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire7 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire7.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire7)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpalettewire8 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpalettewire8.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpalettewire8)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogpluginwire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogpluginwire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogpluginwire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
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
TH_SEGMENT=dialogthemewire timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogthemewire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogthemewire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogthemewire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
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
TH_SEGMENT=dialogvariantwire timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwire.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwire)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
TH_SEGMENT=dialogvariantwire2 timeout 120 "$WORK/unit" > "$EVIDENCE/native_dialogvariantwire2.txt" 2>> "$EVIDENCE/native.err" \
  || { echo "NATIVE RUN FAILED (dialogvariantwire2)"; tail -20 "$EVIDENCE/native.err"; exit 1; }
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
cat "$EVIDENCE/native_base.txt" "$EVIDENCE/native_pxcache.txt" "$EVIDENCE/native_fuzzydbg.txt" "$EVIDENCE/native_evmp.txt" "$EVIDENCE/native_loccmd.txt" "$EVIDENCE/native_fmtfs.txt" "$EVIDENCE/native_oauthpkg.txt" "$EVIDENCE/native_livecfg.txt" "$EVIDENCE/native_provcfg.txt" "$EVIDENCE/native_cfgauth.txt" "$EVIDENCE/native_discws.txt" "$EVIDENCE/native_refcache.txt" "$EVIDENCE/native_ximgturn.txt" "$EVIDENCE/native_ximgturnb.txt" "$EVIDENCE/native_ximgturnc.txt" "$EVIDENCE/native_ximgturnd.txt" "$EVIDENCE/native_ximgturne.txt" "$EVIDENCE/native_ximgturnf.txt" "$EVIDENCE/native_ximgturng.txt" "$EVIDENCE/native_ximgturnh.txt" "$EVIDENCE/native_ximgturni.txt" "$EVIDENCE/native_ximgturnj.txt" "$EVIDENCE/native_ximgturnk.txt" "$EVIDENCE/native_ximgturnl.txt" "$EVIDENCE/native_ximgturnm.txt" "$EVIDENCE/native_ximgturnn.txt" "$EVIDENCE/native_ximgturno.txt" "$EVIDENCE/native_ximgturnp.txt" "$EVIDENCE/native_toolreq.txt" "$EVIDENCE/native_driveloop.txt" "$EVIDENCE/native_keyedit.txt" "$EVIDENCE/native_histwire.txt" "$EVIDENCE/native_fuzzywire.txt" "$EVIDENCE/native_argvwire.txt" "$EVIDENCE/native_optwire.txt" "$EVIDENCE/native_visualrow.txt" "$EVIDENCE/native_settlewire.txt" "$EVIDENCE/native_paintwire.txt" "$EVIDENCE/native_capswire.txt" "$EVIDENCE/native_themewire.txt" "$EVIDENCE/native_mousewire.txt" "$EVIDENCE/native_selwire.txt" "$EVIDENCE/native_scrollwire.txt" "$EVIDENCE/native_toastwire.txt" "$EVIDENCE/native_manualwire.txt" "$EVIDENCE/native_multiclickwire.txt" "$EVIDENCE/native_themediscwire.txt" "$EVIDENCE/native_builtinwire.txt" "$EVIDENCE/native_v2wire.txt" "$EVIDENCE/native_widewire.txt" "$EVIDENCE/native_graphewire.txt" "$EVIDENCE/native_editwire.txt" "$EVIDENCE/native_undowire.txt" "$EVIDENCE/native_legacywire.txt" "$EVIDENCE/native_altwire.txt" "$EVIDENCE/native_ctrlshiftwire.txt" "$EVIDENCE/native_acmovewire.txt" "$EVIDENCE/native_visualwire.txt" "$EVIDENCE/native_fnkeywire.txt" "$EVIDENCE/native_x10wire.txt" "$EVIDENCE/native_urxvt.txt" "$EVIDENCE/native_altctrlwire.txt" "$EVIDENCE/native_keypadwire.txt" "$EVIDENCE/native_shiftabwire.txt" "$EVIDENCE/native_ctrltabwire.txt" "$EVIDENCE/native_alttabwire.txt" "$EVIDENCE/native_unreadwire.txt" "$EVIDENCE/native_tabselectwire.txt" "$EVIDENCE/native_reopenwire.txt" "$EVIDENCE/native_tabhistwire.txt" "$EVIDENCE/native_leaderwire.txt" "$EVIDENCE/native_variantwire.txt" "$EVIDENCE/native_modelcyclewire.txt" "$EVIDENCE/native_scrollkeywire.txt" "$EVIDENCE/native_homeendwire.txt" "$EVIDENCE/native_palettewire.txt" "$EVIDENCE/native_palettewire2.txt" "$EVIDENCE/native_openmenuwire.txt" "$EVIDENCE/native_openmenuwire2.txt" "$EVIDENCE/native_bgwire.txt" "$EVIDENCE/native_bgwire2.txt" "$EVIDENCE/native_pastewire.txt" "$EVIDENCE/native_pastewire2.txt" "$EVIDENCE/native_dialognavwire.txt" "$EVIDENCE/native_dialognavwire2.txt" "$EVIDENCE/native_dialogfilterwire.txt" "$EVIDENCE/native_dialogfilterwire2.txt" "$EVIDENCE/native_dialoggrapheme.txt" "$EVIDENCE/native_dialoggrapheme2.txt" "$EVIDENCE/native_dialogfuzzywire.txt" "$EVIDENCE/native_dialogfuzzywire2.txt" "$EVIDENCE/native_dialogaccentwire.txt" "$EVIDENCE/native_dialogaccentwire2.txt" "$EVIDENCE/native_dialoggroupwire.txt" "$EVIDENCE/native_dialoggroupwire2.txt" "$EVIDENCE/native_dialogfieldwire.txt" "$EVIDENCE/native_dialogfieldwire2.txt" "$EVIDENCE/native_dialogstatewire_0.txt" "$EVIDENCE/native_dialogstatewire_1.txt" "$EVIDENCE/native_dialogstatewire_2.txt" "$EVIDENCE/native_dialogstatewire_3.txt" "$EVIDENCE/native_dialogstatewire_4.txt" "$EVIDENCE/native_dialogstatewire_5.txt" "$EVIDENCE/native_dialogstatewire_6.txt" "$EVIDENCE/native_dialogstatewire_7.txt" "$EVIDENCE/native_dialogskipwire.txt" "$EVIDENCE/native_dialogskipwire2.txt" "$EVIDENCE/native_dialogskipwire3.txt" "$EVIDENCE/native_dialogskipwire4.txt" "$EVIDENCE/native_dialogorderwire.txt" "$EVIDENCE/native_dialogorderwire2.txt" "$EVIDENCE/native_dialogorderwire3.txt" "$EVIDENCE/native_dialogorderwire4.txt" "$EVIDENCE/native_dialogthresholdwire.txt" "$EVIDENCE/native_dialogthresholdwire2.txt" "$EVIDENCE/native_dialogthresholdwire3.txt" "$EVIDENCE/native_dialogthresholdwire4.txt" "$EVIDENCE/native_dialogthresholdwire5.txt" "$EVIDENCE/native_dialogthresholdwire6.txt" "$EVIDENCE/native_dialogthresholdwire7.txt" "$EVIDENCE/native_dialogthresholdwire8.txt" "$EVIDENCE/native_dialogmodelwire.txt" "$EVIDENCE/native_dialogmodelwire2.txt" "$EVIDENCE/native_dialogmodelwire3.txt" "$EVIDENCE/native_dialogmodelwire4.txt" "$EVIDENCE/native_dialogmodelwire5.txt" "$EVIDENCE/native_dialogmodelwire6.txt" "$EVIDENCE/native_dialogmodelwire7.txt" "$EVIDENCE/native_dialogmodelwire8.txt" "$EVIDENCE/native_dialogkindwire.txt" "$EVIDENCE/native_dialogkindwire2.txt" "$EVIDENCE/native_dialogkindwire3.txt" "$EVIDENCE/native_dialogkindwire4.txt" "$EVIDENCE/native_dialogkindwire5.txt" "$EVIDENCE/native_dialogkindwire6.txt" "$EVIDENCE/native_dialogkindwire7.txt" "$EVIDENCE/native_dialogkindwire8.txt" "$EVIDENCE/native_dialogfooterwire.txt" "$EVIDENCE/native_dialogfooterwire2.txt" "$EVIDENCE/native_dialogfooterwire3.txt" "$EVIDENCE/native_dialogfooterwire4.txt" "$EVIDENCE/native_dialogfooterwire5.txt" "$EVIDENCE/native_dialogfooterwire6.txt" "$EVIDENCE/native_dialogfooterwire7.txt" "$EVIDENCE/native_dialogfooterwire8.txt" "$EVIDENCE/native_dialogmodelorderwire.txt" "$EVIDENCE/native_dialogmodelorderwire2.txt" "$EVIDENCE/native_dialogmodelorderwire3.txt" "$EVIDENCE/native_dialogmodelorderwire4.txt" "$EVIDENCE/native_dialogmodelorderwire5.txt" "$EVIDENCE/native_dialogmodelorderwire6.txt" "$EVIDENCE/native_dialogmodelorderwire7.txt" "$EVIDENCE/native_dialogmodelorderwire8.txt" "$EVIDENCE/native_dialogpalettewire.txt" "$EVIDENCE/native_dialogpalettewire2.txt" "$EVIDENCE/native_dialogpalettewire3.txt" "$EVIDENCE/native_dialogpalettewire4a.txt" "$EVIDENCE/native_dialogpalettewire4b.txt" "$EVIDENCE/native_dialogpalettewire5.txt" "$EVIDENCE/native_dialogpalettewire6.txt" "$EVIDENCE/native_dialogpalettewire7.txt" "$EVIDENCE/native_dialogpalettewire8.txt" "$EVIDENCE/native_dialogpluginwire.txt" "$EVIDENCE/native_dialogpluginwire2.txt" "$EVIDENCE/native_dialogpluginwire3a.txt" "$EVIDENCE/native_dialogpluginwire3b.txt" "$EVIDENCE/native_dialogpluginwire4a.txt" "$EVIDENCE/native_dialogpluginwire4b.txt" "$EVIDENCE/native_dialogpluginwire5a.txt" "$EVIDENCE/native_dialogpluginwire5b.txt" "$EVIDENCE/native_dialogpluginwire6a.txt" "$EVIDENCE/native_dialogpluginwire6b.txt" "$EVIDENCE/native_dialogpluginwire7a.txt" "$EVIDENCE/native_dialogpluginwire7b.txt" "$EVIDENCE/native_dialogpluginwire8a.txt" "$EVIDENCE/native_dialogpluginwire8b.txt" "$EVIDENCE/native_dialogthemewire.txt" "$EVIDENCE/native_dialogthemewire2.txt" "$EVIDENCE/native_dialogthemewire3a.txt" "$EVIDENCE/native_dialogthemewire3b.txt" "$EVIDENCE/native_dialogthemewire4a.txt" "$EVIDENCE/native_dialogthemewire4b.txt" "$EVIDENCE/native_dialogthemewire5a.txt" "$EVIDENCE/native_dialogthemewire5b.txt" "$EVIDENCE/native_dialogthemewire6a.txt" "$EVIDENCE/native_dialogthemewire6b.txt" "$EVIDENCE/native_dialogthemewire7a.txt" "$EVIDENCE/native_dialogthemewire7b.txt" "$EVIDENCE/native_dialogthemewire8a.txt" "$EVIDENCE/native_dialogthemewire8b.txt" "$EVIDENCE/native_dialogvariantwire.txt" "$EVIDENCE/native_dialogvariantwire2.txt" "$EVIDENCE/native_dialogvariantwire3a.txt" "$EVIDENCE/native_dialogvariantwire3b.txt" "$EVIDENCE/native_dialogvariantwire4a.txt" "$EVIDENCE/native_dialogvariantwire4b.txt" "$EVIDENCE/native_dialogvariantwire5a.txt" "$EVIDENCE/native_dialogvariantwire5b.txt" "$EVIDENCE/native_dialogvariantwire6a.txt" "$EVIDENCE/native_dialogvariantwire6b.txt" "$EVIDENCE/native_dialogvariantwire7a.txt" "$EVIDENCE/native_dialogvariantwire7b.txt" "$EVIDENCE/native_dialogvariantwire8a.txt" "$EVIDENCE/native_dialogvariantwire8b.txt" > "$EVIDENCE/native.txt"
if cmp -s "$EVIDENCE/oracle1.txt" "$EVIDENCE/native.txt"; then
  step "native 0 diff vs oracle ($(wc -l < "$EVIDENCE/native.txt") lines)"
else
  diff "$EVIDENCE/oracle1.txt" "$EVIDENCE/native.txt" > "$EVIDENCE/native_diff.txt" || true
  echo "NATIVE DIFF (see native_diff.txt)"; head -20 "$EVIDENCE/native_diff.txt"; exit 1
fi
echo "native rc0 (WIP, pending xiaomao/bear serial rerun)"
exit 0
