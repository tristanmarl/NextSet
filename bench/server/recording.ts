// Pure: the requests of a run without anything that differs from run to run ("Recordings" in
// bench/README.md). What cannot be named stays as it is, so that the comparison shows it.
import type { Event } from "./lines";

export type LogEntry = {
  method: string;
  path: string;
  status: number;
  headers?: Record<string, string>;
  body?: string;
  fault?: string;
};
export type Request = {
  method: string;
  path: string;
  headers: Record<string, string>;
  body: unknown;
  fault: string | null;
};

// "start", "end", "end+1" (the history cursor) per workout, "start 2" for the second one.
function timeNames(events: Event[]): Map<number, string> {
  const sessions = new Map<string, { start?: number; end?: number }>();
  for (const { name, data } of events) {
    if (name !== "session") {
      continue;
    }
    const session = sessions.get(String(data.id)) ?? {};
    session.start = data.startTime ?? session.start;
    session.end = data.endTime ?? session.end;
    sessions.set(String(data.id), session);
  }
  const names = new Map<number, string>();
  const put = (ms: number, name: string) => names.has(ms) || names.set(ms, name);
  [...sessions.values()]
    .filter((s) => s.start != null)
    .sort((a, b) => a.start! - b.start!)
    .forEach(({ start, end }, i) => {
      const number = i === 0 ? "" : " " + (i + 1);
      put(start! * 1000, "start" + number);
      if (end != null) {
        put(end * 1000, "end" + number);
        put(end * 1000 + 1, "end+1" + number);
      }
    });
  return names;
}

export function record(log: LogEntry[], events: Event[], programId: string): Request[] {
  const times = timeNames(events);
  const sets = new Map<string, string>();

  // A value of a body or of a url, "key" being the name it has there.
  function named(value: unknown, key: string): unknown {
    if (Array.isArray(value)) {
      return value.map((v) => named(v, key));
    }
    if (value !== null && typeof value === "object") {
      // Sorted keys: their order says nothing, and the sets are numbered in this order.
      const entries = Object.entries(value).sort(([a], [b]) => (a < b ? -1 : 1));
      return Object.fromEntries(entries.map(([k, v]) => [k, named(v, k)]));
    }
    if (key === "setId" && typeof value === "string") {
      if (!sets.has(value)) {
        sets.set(value, "set " + (sets.size + 1));
      }
      return sets.get(value);
    }
    if (value === programId) {
      return "program";
    }
    return times.get(value as number) ?? value;
  }

  const inUrl = (text: string) => times.get(Number(text)) ?? String(named(text, ""));

  function path(full: string): string {
    const url = new URL(full, "http://bench");
    const route = url.pathname.replace("/api/v1", "").split("/").map(inUrl).join("/");
    const query = [...url.searchParams].sort(([a], [b]) => (a < b ? -1 : 1)).map(([k, v]) => `${k}=${inUrl(v)}`);
    return query.length ? `${route}?${query.join("&")}` : route;
  }

  // Only what the app sets itself: the rest is the simulator's, and the key stays out.
  function headers(all: Record<string, string>): Record<string, string> {
    const own = Object.entries(all)
      .map(([k, v]) => [k.toLowerCase(), v])
      .filter(([k]) => k === "content-type" || k.startsWith("x-"))
      .sort(([a], [b]) => (a < b ? -1 : 1));
    return Object.fromEntries(
      own.map(([k, v]) => {
        if (k === "x-liftosaur-client") {
          return [k, v.replace(/\/.*$/, "/*")];
        }
        // Made up by the app for every new installation.
        return [k, k === "x-liftosaur-device-id" && /^nextset-[a-z0-9]{24}$/.test(v) ? "*" : v];
      })
    );
  }

  function body(text: string | undefined): unknown {
    if (text == null) {
      return null;
    }
    try {
      return named(JSON.parse(text), "");
    } catch {
      return text;
    }
  }

  const requests: Request[] = [];
  for (const entry of log) {
    const request: Request = {
      method: entry.method,
      path: path(entry.path),
      headers: headers(entry.headers ?? {}),
      body: body(entry.body),
      fault: entry.fault ?? null,
    };
    // Without a connection the number of equal attempts depends on timing.
    const last = requests[requests.length - 1];
    if (!(request.fault === "nophone" && last && difference(last, request) == null)) {
      requests.push(request);
    }
  }
  return requests;
}

// The first field that differs; the order of keys does not count.
function difference(a: unknown, b: unknown, field = ""): { field: string; a: unknown; b: unknown } | null {
  if (a !== null && b !== null && typeof a === "object" && typeof b === "object" && Array.isArray(a) === Array.isArray(b)) {
    for (const key of [...new Set([...Object.keys(a), ...Object.keys(b)])].sort()) {
      const name = Array.isArray(a) ? `${field}[${key}]` : field ? `${field}.${key}` : key;
      const found = difference((a as any)[key], (b as any)[key], name);
      if (found) {
        return found;
      }
    }
    return null;
  }
  return a === b ? null : { field, a, b };
}

// What is wrong with a run compared to its recording, or null. Requests count from 1.
export function compareRecording(recorded: Request[], now: Request[]): string | null {
  const show = (v: unknown) => (v === undefined ? "nothing" : JSON.stringify(v));
  for (let i = 0; i < Math.max(recorded.length, now.length); i++) {
    const [a, b] = [recorded[i], now[i]];
    if (!a || !b) {
      const { method, path } = (a ?? b)!;
      return `request ${i + 1}: ${method} ${path} ${a ? "was recorded and not sent" : "was sent and is not in the recording"}`;
    }
    const found = difference(a, b);
    if (found) {
      return `request ${i + 1}, ${found.field}: recorded ${show(found.a)}, now ${show(found.b)}`;
    }
  }
  return null;
}
