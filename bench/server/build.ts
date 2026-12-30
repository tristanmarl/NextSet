// Bundles a bench entry point together with Liftosaur's code. Running Liftosaur's TypeScript
// directly does not work: its phone code imports React Native modules, which the bundle replaces
// with the stubs Liftosaur ships.
//   bun bench/server/build.ts <entry.ts>   prints the path of the bundle
import { existsSync, readFileSync } from "fs";
import { homedir } from "os";
import path from "path";

const commit = readFileSync(path.join(import.meta.dir, "../setup.sh"), "utf8").match(/^COMMIT=([0-9a-f]{40})$/m)![1];
export const benchRoot = process.env.NEXTSET_BENCH || path.join(homedir(), ".cache/nextset-bench");
const liftosaur = path.join(benchRoot, "liftosaur-" + commit.slice(0, 7));

export async function build(entry: string): Promise<string> {
  if (!existsSync(path.join(liftosaur, "node_modules"))) {
    throw new Error(`No Liftosaur in ${liftosaur}: run bench/setup.sh`);
  }
  const stub = (file: string) => path.join(liftosaur, "src/utils/rnStubs", file);
  const shim = path.join(liftosaur, "src/utils/uniwindSsrShim.js");
  const name = path.basename(entry, ".ts");
  const result = await Bun.build({
    entrypoints: [entry],
    outdir: path.join(benchRoot, "build", name),
    target: "bun",
    format: "esm",
    // BENCH_DIR: a bundle runs from outside the repo.
    define: { __DEV__: "false", BENCH_DIR: JSON.stringify(path.join(import.meta.dir, "..")) },
    // Native modules nothing here calls.
    external: ["sharp", "@resvg/resvg-wasm", "encoding"],
    plugins: [
      {
        name: "bench",
        setup(b) {
          // "liftosaur/lambda/index" is a file of the clone, "liftosaur/node_modules/x" a package of it.
          b.onResolve({ filter: /^liftosaur\// }, (a) => ({
            path: Bun.resolveSync("./" + a.path.slice("liftosaur/".length), liftosaur),
          }));
          b.onLoad({ filter: /\/src\/specs\/Native[^/]*\.ts$/ }, () => ({
            contents: "export default null;",
            loader: "ts",
          }));
          b.onResolve({ filter: /^react-native-gesture-handler(\/.*)?$/ }, () => ({ path: stub("gestureHandler.js") }));
          b.onResolve({ filter: /^react-native-reanimated(\/.*)?$/ }, () => ({ path: stub("reanimated.js") }));
          b.onResolve({ filter: /^react-native-haptic-feedback$/ }, () => ({ path: stub("hapticFeedback.js") }));
          b.onResolve({ filter: /^(react-native|uniwind\/components)$/ }, (a) =>
            a.importer.includes("/uniwind/") ? undefined : { path: shim }
          );
        },
      },
    ],
  });
  if (!result.success) {
    throw new Error("Build failed:\n" + result.logs.slice(0, 10).join("\n"));
  }
  return result.outputs[0].path;
}

if (import.meta.main) {
  console.log(await build(path.resolve(process.argv[2])));
}
