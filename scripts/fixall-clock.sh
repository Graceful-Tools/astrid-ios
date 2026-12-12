#!/bin/bash
# fixall-clock.sh — how much of a scheduled /fixall run is left (ADEV-855).
#
# scripts/fixall-loop.sh exports the run's clock before the session starts:
#   ASTRID_FIXALL_STARTED_AT     epoch seconds the run started
#   ASTRID_FIXALL_SOFT_DEADLINE  after this, take no new work (FIXALL_SOFT_MINUTES, default 90)
#   ASTRID_FIXALL_HARD_DEADLINE  the watchdog kills the run here (FIXALL_MAX_MINUTES, default 120)
#
# The run checks this before each new step: a claim, an attention item, an Inbox idea, a spilled
# task, or starting a gate. One line out, always starting "CLOCK:".
#   exit 0  work may start (or there is no deadline: an interactive session)
#   exit 3  past the soft deadline: start nothing new; finish the gate already running and land,
#           or commit the work on its branch for the next run
#
# Why: on 2026-12-10 the watchdog killed a run partway through its own predeploy. The work was
# committed, but the gate's hour was thrown away and the next run started it again.

set -u

START="${ASTRID_FIXALL_STARTED_AT:-}"
SOFT="${ASTRID_FIXALL_SOFT_DEADLINE:-}"
HARD="${ASTRID_FIXALL_HARD_DEADLINE:-}"

if ! [[ "$START" =~ ^[0-9]+$ && "$SOFT" =~ ^[0-9]+$ && "$HARD" =~ ^[0-9]+$ ]]; then
  echo "CLOCK: no deadline (not a scheduled run)"
  exit 0
fi

NOW=$(date +%s)
minutes() { local s=$1; [ "$s" -lt 0 ] && s=0; echo $(((s + 59) / 60)); }
ELAPSED=$(((NOW - START) / 60))
TO_HARD=$(minutes $((HARD - NOW)))

if [ "$NOW" -ge "$SOFT" ]; then
  echo "CLOCK: past the soft deadline (${ELAPSED}m in) — take no new work; finish the current gate and land, or commit on the branch for the next run. ${TO_HARD}m to the watchdog."
  exit 3
fi

echo "CLOCK: ${ELAPSED}m in, $(minutes $((SOFT - NOW)))m to the soft deadline, ${TO_HARD}m to the watchdog."
exit 0
