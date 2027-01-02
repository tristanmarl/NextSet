import { dieUpload } from "./die";
import { discard } from "./discard";
import { endingScenarios } from "./endings";
import { exerciseScenarios } from "./exercises";
import { faultScenarios } from "./faults";
import { full } from "./full";
import { liveScenarios } from "./live";
import { lostFinish, lostSets, lostStart } from "./lost";
import { offline } from "./offline";
import { receiveScenarios } from "./receive";
import { sameday } from "./sameday";
import { blocked, programChanged } from "./stuck";
import { sweeps } from "./sweep";
import { edits, kilos, largest, noweight, partial, pounds, questions, queue4, sixty, superset, timed } from "./today";
import type { Scenario } from "./types";

export const scenarios: Scenario[] = [
  ...[full, offline, lostStart, lostSets, lostFinish, discard, sameday, dieUpload],
  ...[queue4, partial, edits, sixty, pounds, kilos, timed, questions, noweight, superset, programChanged, blocked],
  ...faultScenarios,
  ...liveScenarios,
  ...endingScenarios,
  ...receiveScenarios,
  ...exerciseScenarios,
  ...sweeps,
  largest,
];
