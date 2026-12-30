// The fault table of bench/README.md.
export type Fault = { what: string; ms?: number };

const known = ["lost", "noreply", "nophone", "toobig", "nomemory", "cut", "401", "429", "500", "slow"];

export class Faults {
  private rules: { match: string; fault: Fault; left: number }[] = [];
  private gone = 0;
  // One per "gone": did a request run into it?
  private cuts: { requests: number | "all"; met: boolean }[] = [];

  add(match: string, what: string, times = 1): void {
    const [name, ms] = String(what).split(" ");
    if (!known.includes(name) || (name === "slow" && !(Number(ms) >= 0))) {
      throw new Error("Unknown fault: " + what);
    }
    this.rules.push({ match, fault: name === "slow" ? { what: name, ms: Number(ms) } : { what: name }, left: times });
  }

  cut(requests: number | "all"): void {
    this.gone = requests === "all" ? Infinity : requests;
    this.cuts.push({ requests, met: false });
  }

  back(): void {
    this.gone = 0;
  }

  // What a scenario set up and no request ran into.
  unused(): string[] {
    return [
      ...this.rules.filter((r) => r.left > 0).map((r) => `fault ${r.fault.what} "${r.match}": ${r.left} never used`),
      ...this.cuts.filter((c) => !c.met).map((c) => `gone ${c.requests} met no request`),
    ];
  }

  // The fault for this request, if any. "request" is "METHOD /path" without /api/v1.
  take(request: string): Fault | undefined {
    if (this.gone > 0) {
      this.gone -= 1;
      this.cuts[this.cuts.length - 1].met = true;
      return { what: "nophone" };
    }
    const rule = this.rules.find((r) => r.left > 0 && request.includes(r.match));
    if (rule) {
      rule.left -= 1;
      return rule.fault;
    }
    return undefined;
  }
}

export type Reply = { status: number; body: string; delayMs?: number };

// What the app gets. "serve" runs the request on Liftosaur's server.
export async function applyFault(fault: Fault | undefined, serve: () => Promise<Reply>): Promise<Reply> {
  // A Connect IQ code cannot come from a server: the bench build takes it from the body.
  const code = (n: number): Reply => ({ status: 200, body: JSON.stringify({ _benchCode: n }) });
  switch (fault?.what) {
    case undefined:
      return serve();
    case "lost":
      return code(-300);
    case "nophone":
      return code(-104);
    case "noreply":
      await serve();
      return code(-300);
    case "toobig":
      await serve();
      return code(-402);
    case "nomemory":
      await serve();
      return code(-403);
    case "cut": {
      const reply = await serve();
      return { status: reply.status, body: reply.body.slice(0, Math.floor(reply.body.length / 2)) };
    }
    case "slow":
      return { ...(await serve()), delayMs: fault.ms };
    default:
      return {
        status: Number(fault.what),
        body: JSON.stringify({ error: { code: "bench", message: "Bench fault" } }),
      };
  }
}
