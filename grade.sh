#!/usr/bin/env bash
# Grade EX280 practice exercises. Safe to run as many times as you like.
# shellcheck source=lib/common.sh
source "$(dirname "$0")/lib/common.sh"

usage() {
  cat <<EOF
Usage: ./grade.sh [<module>... | all]     grade active modules (default) or the given ones
       ./grade.sh --history [N]          show the last N (default 30) results
EOF
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  --history)
    [ -f "$HISTORY_FILE" ] || { info "No history yet"; exit 0; }
    { echo "date,time,module,passed,total,percent"; tail -n "${2:-30}" "$HISTORY_FILE" | sed 's/ /,/'; } | column -t -s,
    exit 0 ;;
esac

use_admin_kc
if [ $# -gt 0 ]; then MODS=$(resolve_modules "$@") || exit 1; else MODS=$(active_list); fi
[ -n "${MODS// /}" ] || die "No active modules. Run ./setup.sh <module> first (or ./grade.sh <module>)."

SUMMARY=""; SUM_PCT=0; COUNT=0
for m in $MODS; do
  load_module "$m"
  title "Grading: $m - $MOD_TITLE"
  is_active "$m" || warn "Module '$m' is not active (setup not run) - results may be meaningless"
  grade_reset
  mod_grade
  if [ "$TOTAL_N" -eq 0 ] && [ "$SKIP_N" -eq 0 ]; then
    SUMMARY="$SUMMARY$(printf '  %-12s reference only (not graded)' "$m")"$'\n'
    continue
  fi
  pct=0; [ "$TOTAL_N" -gt 0 ] && pct=$(( PASS_N * 100 / TOTAL_N ))
  line="  ${BD}Score: $PASS_N/$TOTAL_N ($pct%)${N}"
  [ "$SKIP_N" -gt 0 ] && line="$line  (skipped: $SKIP_N - not counted)"
  echo "$line"
  mkdir -p "$STATE_DIR"
  echo "$(date '+%F %T'),$m,$PASS_N,$TOTAL_N,$pct" >> "$HISTORY_FILE"
  SUMMARY="$SUMMARY$(printf '  %-12s %3s/%-3s %3s%%' "$m" "$PASS_N" "$TOTAL_N" "$pct")"$'\n'
  SUM_PCT=$((SUM_PCT + pct)); COUNT=$((COUNT + 1))
done

title "Summary"
printf '%s' "$SUMMARY"
if [ "$COUNT" -gt 1 ]; then
  AVG=$((SUM_PCT / COUNT))
  if [ "$AVG" -ge "$PASS_MARK" ]; then echo "  ${BD}Overall: ${G}$AVG% - PASS${N} (pass mark $PASS_MARK%)"
  else echo "  ${BD}Overall: ${R}$AVG% - FAIL${N} (pass mark $PASS_MARK%)"; fi
fi
if [ -f "$EXAM_FILE" ]; then
  EL=$(( $(date +%s) - $(cat "$EXAM_FILE") ))
  printf '  Exam time used: %dh %02dm' $((EL / 3600)) $((EL % 3600 / 60))
  [ "$EL" -gt "$EXAM_SECONDS" ] && printf '  %s(over the 3h limit)%s' "$R" "$N"
  echo
fi
