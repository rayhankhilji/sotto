#!/usr/bin/env bash
# Runs a command and re-emits compiler errors as GitHub annotations, so failures are readable from the
# check-run annotations API even when job logs aren't. Exit status is the command's.
#   scripts/ci/annotate.sh tsc  -- bunx tsc -b --pretty false
#   scripts/ci/annotate.sh swift -- swift build
#   scripts/ci/annotate.sh any  -- some-command   (only the fallback annotation)
set -uo pipefail
kind="$1"; shift; [ "${1:-}" = "--" ] && shift
log="$(mktemp)"
"$@" 2>&1 | tee "$log"
status=${PIPESTATUS[0]}
# A function, not a case inside $(…): macOS's bash 3.2 can't parse case patterns in a command substitution.
annotate() {
case "$kind" in
  # src/a.ts(12,5): error TS2322: Type 'x' is not assignable…
  tsc) sed -nE 's/^([^(]+)\(([0-9]+),([0-9]+)\): error (TS[0-9]+): (.*)$/::error file=\1,line=\2,col=\3,title=\4::\5/p' "$log" ;;
  # /path/Sources/X.swift:12:5: error: cannot find 'y' in scope   (compiler)
  # /path/Tests/XTests.swift:12: error: -[XTests testY] : XCTAssertEqual failed   (XCTest)
  # ✘ Test "y" recorded an issue at XTests.swift:12:5: Expectation failed   (Swift Testing)
  swift) sed -nE \
    -e "s#${GITHUB_WORKSPACE:-$PWD}/##g" \
    -e 's/^([^: ]+\.swift):([0-9]+):([0-9]+): error: (.*)$/::error file=\1,line=\2,col=\3,title=swift::\4/p' \
    -e 's/^([^: ]+\.swift):([0-9]+): error: (.*)$/::error file=\1,line=\2,title=XCTest::\3/p' \
    -e 's/^.*recorded an issue at ([^: ]+\.swift):([0-9]+):([0-9]+): (.*)$/::error file=\1,line=\2,col=\3,title=Swift Testing::\4/p' \
    "$log" ;;
  *) ;;
esac
}
annotations="$(annotate)"
[ -n "$annotations" ] && echo "$annotations"
if [ "$status" -ne 0 ] && [ -z "$annotations" ] && ! grep -q '^::error' "$log"; then
  echo "::error title=$kind failed::'$*' exited with $status. The last lines: $(tail -n 5 "$log" | tr '\n' ' ' | cut -c1-900)"
fi
rm -f "$log"
exit "$status"
