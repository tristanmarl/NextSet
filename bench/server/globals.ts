// What Liftosaur's code expects to find. Import this before anything of Liftosaur.
const g = globalThis as any;
g.__API_HOST__ = "https://www.liftosaur.com";
g.__HOST__ = "https://www.liftosaur.com";
g.__ENV__ = "prod";
g.__FULL_COMMIT_HASH__ = "bench";
g.__COMMIT_HASH__ = "bench";
g.Rollbar = { configure: () => undefined };
g.awslambda = { streamifyResponse: (handler: unknown) => handler };
g.requestAnimationFrame = g.requestAnimationFrame ?? ((f: () => void) => setTimeout(f, 0));
// Liftosaur talks to itself through the mock fetch only. Nothing may leave this Mac.
g.fetch = async (url: unknown) => {
  throw new Error("Network access in the bench: " + String(url));
};
