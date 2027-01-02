// Liftoscript texts. "warmup: none" keeps Liftosaur from adding its default warmups. Bodyweight
// exercises have 0kg: the phone cannot tick a set without any weight in one tap. The bench press adds
// to the program's weight, so a progression that runs twice shows (lp sets it from the lifted one).
export type Unit = "kg" | "lb";

function small(unit: Unit): string {
  const w = (kg: number, lb: number) => (unit === "kg" ? kg + "kg" : lb + "lb");
  const lp = (kg: number, lb: number) => `progress: lp(${w(kg, lb)})`;
  const add = `progress: custom() {~ if (completedReps >= reps) { weights += ${w(2.5, 5)} } ~}`;
  return `# Week 1
## Day 1
Squat / 2x5 / ${w(60, 135)} / warmup: 1x5 50% / ${lp(2.5, 5)}
Bench Press / 2x8 / ${w(40, 95)} / warmup: none / ${add}
Chin Up / 2x6 / ${w(0, 0)} / warmup: none

## Day 2
Deadlift / 2x5 / ${w(80, 185)} / warmup: none / ${lp(5, 10)}
Overhead Press / 3x5 / ${w(30, 65)} / warmup: none / ${lp(2.5, 5)}
Pull Up / 2x8 / ${w(0, 0)} / warmup: none`;
}

function week8(unit: Unit): string {
  const weight = unit === "kg" ? "40kg" : "95lb";
  const names = ["Squat", "Bench Press", "Deadlift", "Overhead Press", "Bent Over Row", "Lat Pulldown"];
  const day = names.map((n) => `${n} / 4x8 / ${weight} / warmup: none`).join("\n");
  return "# Week 1\n" + [1, 2, 3, 4, 5, 6, 7, 8].map((n) => `## Day ${n}\n${day}`).join("\n\n");
}

const days = (list: string[]) => list.map((day, i) => `## Day ${i + 1}\n${day}`).join("\n\n");
const weeks = (list: string[]) => list.map((week, i) => `# Week ${i + 1}\n${week}`).join("\n\n");

// One exercise per day, so no progression reaches another day.
const fiveDays = () =>
  weeks([
    days(["Squat", "Deadlift", "Overhead Press", "Bent Over Row", "Leg Press"].map((n) => `${n} / 2x5 / 60kg / warmup: none / progress: lp(2.5kg)`)),
  ]);

const ten = [
  "Squat", "Bench Press", "Deadlift", "Overhead Press", "Bent Over Row", "Lat Pulldown", "Leg Press",
  "Triceps Pushdown", "Lying Leg Curl", "Standing Calf Raise",
];
// 60 sets with the warmups: the most a day may have.
const full = (kg: string, progress: string) =>
  ten.map((n) => `${n} / 4x5 / ${kg} / warmup: 1x5 50%, 1x3 75%${progress}`).join("\n");
const sixty = () => weeks([days([full("60kg", " / progress: lp(2.5kg)"), "Chin Up / 2x6 / 0kg / warmup: none"])]);
const largest = () => weeks([days([1, 2, 3, 4, 5].map(() => full("40kg", "")))]);

// 12 exercises, one set each (two for Squat so logging the first starts a rest): at the watch's
// exercise limit while staying below the simulator's 16 KB reply limit. Only Squat progresses
// (40kg is exact for all twelve).
const twelveNames = [...ten, "Incline Bench Press", "Front Squat"];
const twelve = () =>
  weeks([
    days([
      twelveNames
        .map((n, i) => `${n} / ${i === 0 ? "2x5" : "1x5"} / 40kg / warmup: none${i === 0 ? " / progress: lp(2.5kg)" : ""}`)
        .join("\n"),
      "Chin Up / 1x6 / 0kg / warmup: none",
    ]),
  ]);

// Fractions, with equipment whose plates or steps do not all make them.
const pounds = () =>
  weeks([
    days([
      `Squat / 2x5 / 135lb / warmup: 1x5 50% / progress: lp(5lb)
Bench Press / 2x8 / 97.5lb / warmup: none / progress: lp(2.5lb)
Bicep Curl, Cable / 2x10 / 22.5lb / warmup: none`,
      "Chin Up / 2x6 / 0lb / warmup: none",
    ]),
  ]);
// Weights in kg for an account that counts in lb.
const kilos = () => weeks([days([
  `Squat / 2x5 / 60kg / warmup: 1x5 50% / progress: lp(2.5kg)
Bench Press / 2x8 / 42.5kg / warmup: none`,
  "Chin Up / 2x6 / 0kg / warmup: none",
])]);

// A normal, a one-sided and a weighted hold, and a set timer over several reps (EMOM). The holds are
// 2 s, which the robot's lifter hits.
const timed = () =>
  weeks([
    days([
      `Plank / 2x1 / 0kg 2s|0s / warmup: none
Bulgarian Split Squat / 2x1 / 20kg 2s|0s / warmup: none
Glute Bridge / 2x1 / 40kg 2s|0s / warmup: none
Squat / 2x5 / 40kg 2s|0s / warmup: none`,
      "Chin Up / 2x6 / 0kg / warmup: none",
    ]),
  ]);

// 4 s: the app knows of the alert at the end before the 3 s around it begin.
const timedHolds = () => timed().replaceAll("2s|0s", "4s|0s");

const questions = () =>
  weeks([
    days([
      `Squat / 2x5 @8+ / 60kg / warmup: none
Deadlift / 2x5 / 80kg / warmup: none / progress: custom(target+: 5) {~ state.target = state.target ~}
Bench Press / 1x5, 1x5+ / 40kg / warmup: none
Bulgarian Split Squat / 2x8 / 20kg / warmup: none`,
      "Chin Up / 2x6 / 0kg / warmup: none",
    ]),
  ]);

// Equipment and no weight: the watch has to ask.
const noweight = () =>
  weeks([days(["Triceps Dip, Leverage Machine / 2x12 / warmup: none", "Chin Up / 2x6 / 0kg / warmup: none"])]);

const superset = () =>
  weeks([
    days([
      `Squat / 3x5 / 60kg / warmup: none / superset: A / progress: lp(2.5kg)
Bench Press / 3x8 / 40kg / warmup: none / superset: A / progress: lp(2.5kg)`,
      "Chin Up / 2x6 / 0kg / warmup: none",
    ]),
  ]);

// "small" with rests of 20 s: a rest that ends within a scenario.
const quick = (unit: Unit) => small(unit).replace(/^(\S.*?)( \/ warmup:)/gm, "$1 20s$2");

// Day 1 under another name: what the watch synced is not that day any more.
const renamed = (unit: Unit) => small(unit).replace("## Day 1", "## Push");

// A day per sweep iteration: the same day twice within 3 hours would count as recorded already.
export const SWEEP_WEEKS = 45;
const sweep = () =>
  weeks(Array.from({ length: SWEEP_WEEKS }, () => days(Array(2).fill("Squat / 2x5 / 60kg / warmup: none"))));

export const programs: Record<string, (unit: Unit) => string> = {
  small, week8, renamed, quick, fiveDays, sixty, largest, twelve, pounds, kilos, timed, timedHolds, questions, noweight, superset, sweep,
};
