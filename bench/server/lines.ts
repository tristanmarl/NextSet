// The app's output: one "@name {json}" per line (bench/README.md).
export type Event = { name: string; data: any };

export function parse(output: string): { events: Event[]; errors: string[] } {
  const events: Event[] = [];
  const errors: string[] = [];
  for (const line of output.split(/\r?\n/)) {
    if (line.startsWith("Error:")) {
      errors.push(line);
    } else if (line.startsWith("@")) {
      const space = line.indexOf(" ");
      const name = space < 0 ? line.slice(1) : line.slice(1, space);
      try {
        events.push({ name, data: space < 0 ? {} : JSON.parse(line.slice(space + 1)) });
      } catch {
        errors.push("Unreadable line: " + line);
      }
    }
  }
  return { events, errors };
}

// Each dump says again what a session holds: the last one counts. A @set line says by its session
// whether it is history ("where" is on the @session line).
export function sessionsDumped(events: Event[]): Map<string, { session: any; sets: any[] }> {
  const dumped = new Map<string, { session: any; sets: any[] }>();
  for (const { name, data } of events) {
    if (name === "session") {
      dumped.set(String(data.id), { session: data, sets: [] });
    } else if (name === "set") {
      dumped.get(String(data.session))?.sets.push(data);
    }
  }
  return dumped;
}
