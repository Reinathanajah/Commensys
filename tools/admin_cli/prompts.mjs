import process from "node:process";
import readline from "node:readline";

export function parseArgs(argv) {
  const positional = [];
  const flags = {};
  for (let i = 0; i < argv.length; i += 1) {
    const token = argv[i];
    if (token.startsWith("--")) {
      const key = token.slice(2);
      const next = argv[i + 1];
      if (!next || next.startsWith("--")) {
        flags[key] = true;
      } else {
        flags[key] = next;
        i += 1;
      }
    } else {
      positional.push(token);
    }
  }
  return { command: positional[0] || "install", positional, flags };
}

export function createLineReader() {
  const lines = [];
  let waiting = null;
  let closed = false;
  const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });

  rl.on("line", (line) => {
    if (waiting) {
      const resolve = waiting;
      waiting = null;
      resolve(line);
    } else {
      lines.push(line);
    }
  });
  rl.on("close", () => {
    closed = true;
    if (waiting) {
      const resolve = waiting;
      waiting = null;
      resolve("");
    }
  });

  return {
    async readLine() {
      if (lines.length > 0) return lines.shift();
      if (closed) return "";
      return new Promise((resolve) => { waiting = resolve; });
    },
    close() { rl.close(); },
  };
}

export async function promptHiddenTTY(promptText) {
  return new Promise((resolve) => {
    process.stdout.write(promptText);
    const stdin = process.stdin;
    const canRaw = typeof stdin.setRawMode === "function";
    const wasRaw = Boolean(stdin.isRaw);
    if (canRaw) stdin.setRawMode(true);
    stdin.resume();
    let buffer = "";
    let settled = false;
    const cleanup = () => {
      if (canRaw) stdin.setRawMode(wasRaw);
      stdin.pause();
      stdin.removeListener("data", onData);
      stdin.removeListener("end", onEof);
      stdin.removeListener("close", onEof);
    };
    const finish = (val) => {
      if (settled) return;
      settled = true;
      cleanup();
      process.stdout.write("\n");
      resolve(val);
    };
    const onEof = () => finish(buffer);
    const onData = (chunk) => {
      for (const ch of chunk.toString("utf8")) {
        if (ch === "\r" || ch === "\n") { finish(buffer); return; }
        if (ch === "\u0003") { cleanup(); process.stdout.write("\n"); process.exit(130); }
        if (ch === "\u007f" || ch === "\b") {
          if (buffer.length > 0) { buffer = buffer.slice(0, -1); process.stdout.write("\b \b"); }
        } else {
          buffer += ch;
          process.stdout.write("*");
        }
      }
    };
    stdin.on("data", onData);
    stdin.once("end", onEof);
    stdin.once("close", onEof);
  });
}

export async function promptCredentials(flags = {}) {
  let username = flags.username
    ? String(flags.username).trim()
    : String(process.env.COMMENCYS_ADMIN_USERNAME || "").trim();
  let password = flags.password
    ? String(flags.password)
    : String(process.env.COMMENCYS_ADMIN_PASSWORD || "");
  if (username && password) return { username, password };
  const reader = !process.stdin.isTTY ? createLineReader() : null;
  try {
    if (!username) {
      process.stdout.write("username : ");
      username = reader
        ? (await reader.readLine()).trim()
        : await new Promise((resolve) => {
            const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
            rl.question("", (ans) => { rl.close(); resolve(String(ans).trim()); });
          });
    }
    if (!password) {
      if (process.stdin.isTTY) {
        password = await promptHiddenTTY("password : ");
      } else {
        process.stdout.write("password : ");
        password = (await reader.readLine()).trimEnd();
      }
    }
  } finally {
    if (reader) reader.close();
  }
  if (!username || !password) {
    throw new Error("Both username and password are required to access Commensys Admin Web.");
  }
  return { username, password };
}
