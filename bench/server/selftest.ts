// Bundles and runs seeds.ts, which needs Liftosaur's code.
import path from "path";
import { build } from "./build";

await import(await build(path.join(import.meta.dir, "seeds.ts")));
