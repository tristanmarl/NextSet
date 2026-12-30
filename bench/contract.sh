#!/bin/bash
# What Liftosaur does (docs/LIVE_WORKOUT_PLAN.md), one case per row: in process, no port, no simulator.
set -euo pipefail
cd "$(dirname "$0")"
bundle=$(bun server/build.ts contract/run.ts)
exec bun "$bundle"
