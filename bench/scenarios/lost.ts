// The server does the request, the reply gets lost, the app tries again.
import { progressed, save, small, start, sync, uploaded } from "./steps";
import type { Scenario } from "./types";

const lost = (name: string, request: string): Scenario => ({
  name,
  about: `The reply to ${request} is lost`,
  world: small,
  steps: [...sync, ...start, ["log", "all"], ["do", "fault", request, "noreply"], ...save, ...uploaded],
  expect: { records: 1, advanced: 1, weights: progressed, requests: { [request]: 2 } },
});

export const lostStart = lost("lost-start", "POST /workout/start");
export const lostSets = lost("lost-sets", "POST /workout/sets");
export const lostFinish = lost("lost-finish", "POST /workout/finish");
