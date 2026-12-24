#!/usr/bin/env bash
# Counts the lines a pull request changes that a person has to review, and says when it is
# too big. Tests count; left out: docs, lockfiles, translation catalogs and generated files.
#
#   .github/scripts/pr-size.sh [base-ref]     (default: origin/main)
#
# Above WARN lines (default 1,000) it prints a notice. Above FAIL lines (default 1,500) it
# exits 1, unless ALLOW_LARGE=true (CI sets it from the `large-change` label).
set -euo pipefail

base="${1:-origin/main}"
warn="${PR_SIZE_WARN:-1000}"
fail="${PR_SIZE_FAIL:-1500}"

lines=$(git diff --numstat "$base...HEAD" -- . \
  ':(exclude)docs/**' ':(glob,exclude)**/*.md' \
  ':(exclude)mix.lock' ':(exclude)assets/package-lock.json' \
  ':(exclude)priv/gettext/**' ':(exclude)priv/static/**' ':(exclude).agents/**' |
  awk '$1 != "-" { total += $1 + $2 } END { print total + 0 }')

echo "Lines to review: $lines (tests included; docs, lockfiles, catalogs and generated files left out)."

if [ "$lines" -gt "$fail" ] && [ "${ALLOW_LARGE:-false}" != "true" ]; then
  echo "::error::This pull request changes $lines lines; the limit is $fail. Split it: mechanical work (renames, moves, translations) apart from logic, and a new mechanism apart from the feature that uses it. If it truly cannot be split, add the 'large-change' label."
  exit 1
elif [ "$lines" -gt "$warn" ]; then
  echo "::notice::This pull request changes $lines lines; reviews work best under $warn. Consider splitting it."
fi
