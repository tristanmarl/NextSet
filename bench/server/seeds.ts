// Every seed has to give a program that Liftosaur accepts and NextSet can sync:
//   bun bench/server/selftest.ts [seeds]
import { randomScenario } from "./random";
import { createWorld } from "./world";

const seeds = Number(process.argv[2] || 300);
const problems: string[] = [];
for (let seed = 1; seed <= seeds; seed++) {
  try {
    const { world } = randomScenario(seed);
    const made = await createWorld(world);
    // The watch syncs the whole week.
    for (const day of [1, 2, 3, 4]) {
      const reply = await made.api("GET", `/workout/next?programId=${made.programId}&week=1&dayInWeek=${day}`);
      const entries: any[] = reply.workout?.entries ?? [];
      // The limits of source/Model.mc.
      const sets = entries.map((e) => [e.sets.length, e.warmupSets.length]);
      const fits =
        entries.length >= 1 && entries.length <= 12 &&
        sets.every(([s, w]) => s >= 1 && s <= 10 && w <= 4) &&
        sets.flat().reduce((a, b) => a + b, 0) <= 60;
      if (!fits) {
        problems.push(`seed ${seed} day ${day}: ${reply.status} ${JSON.stringify(sets)}`);
      }
    }
  } catch (error) {
    problems.push(`seed ${seed}: ${String((error as Error).message).slice(0, 300)}`);
  }
}
console.log(problems.slice(0, 20).join("\n"));
console.log(`${seeds - problems.length} of ${seeds} seeds fine`);
process.exit(problems.length ? 1 : 0);
