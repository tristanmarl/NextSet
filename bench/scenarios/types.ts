import type { Expect } from "../server/judge";
import type { Unit } from "../server/programs";

export type Step = [string, ...unknown[]];

export type Scenario = {
  name: string;
  about: string;
  device?: string;
  // Left out of a normal run.
  long?: boolean;
  // It fails because of this problem in NextSet. run.sh does not count it until it passes.
  known?: string;
  // false: check 7 has no recording to compare with, on purpose.
  recording?: false;
  prefs?: Record<string, unknown>;
  world: { program: string; unit: Unit };
  steps: Step[];
  expect: Expect;
};
