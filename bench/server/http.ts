// Starts the control server: bun bench/server/http.ts (port BENCH_PORT, default 8787).
// The server itself is app.ts, which has to be bundled with Liftosaur's code first.
import path from "path";
import { build } from "./build";

await import(await build(path.join(import.meta.dir, "app.ts")));
