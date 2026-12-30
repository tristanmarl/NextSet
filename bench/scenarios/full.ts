import { progressed, save, small, start, sync, uploaded } from "./steps";
import type { Scenario } from "./types";

export const full: Scenario = {
  name: "full",
  about: "One workout, everything as planned",
  world: small,
  steps: [...sync, ...start, ["log", "all"], ...save, ...uploaded],
  expect: { records: 1, advanced: 1, weights: progressed },
};
