import { cases } from "./cases";

let failed = 0;
for (const [name, run] of cases) {
  try {
    await run();
    console.log("ok   " + name);
  } catch (error) {
    failed++;
    console.log("FAIL " + name + "\n     " + String((error as Error).message ?? error).slice(0, 400));
  }
}
console.log(`${cases.length - failed} of ${cases.length} cases passed`);
process.exit(failed ? 1 : 0);
