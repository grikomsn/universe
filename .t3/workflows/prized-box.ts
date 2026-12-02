// Provision a Prized box and link it into T3 Code as an environment, in one run: here,
// and on every other main machine in fleet/fleet.toml (over rex).
//
//   t3 workflow start prized-box --key dev --input '{"name":"dev"}'
//   t3 workflow start prized-box --key api-1 --input \
//     '{"name":"api-1","repo":"owner/api","prompt":"Fix the flaky auth test","tier":"pro"}'
//
// Each step shells out to scripts/prized-t3.sh in the lnk repo, which is idempotent, so
// a failed step pauses the run and `t3 workflow resume <run>` picks up where it stopped.
// T3 loads this file from ~/.t3/workflows; globals T3, Effect and Schema come from T3.
// T3 watches that folder, not the symlink's target: after editing, bump `version` and
// re-create the link (`ln -sfn`) so the server reloads it.
import { execFile } from "node:child_process";
import { homedir } from "node:os";

const HOME = homedir();
const SCRIPT = `${HOME}/.config/lnk/scripts/prized-t3.sh`;
const PATH = [`${HOME}/.local/bin`, "/opt/homebrew/bin", process.env.PATH ?? ""].join(":");

const sh = (...args: string[]) =>
  Effect.tryPromise({
    try: () =>
      new Promise<string>((resolve, reject) => {
        execFile(
          SCRIPT,
          args,
          { env: { ...process.env, PATH }, maxBuffer: 16 << 20, timeout: 20 * 60_000 },
          (error, stdout, stderr) => {
            if (error === null) return resolve(stdout.trim());
            const tail = stderr.trim().split("\n").slice(-8).join("\n");
            reject(new Error(`prized-t3 ${args[0]} failed: ${tail || error.message}`));
          },
        );
      }),
    catch: (error) => error,
  });

const Payload = Schema.Struct({
  /** Box name: lowercase letters, digits and dashes. */
  name: Schema.String,
  /** nano, micro, lite, flow (Small), pro (Medium), max, ultra. */
  tier: Schema.optional(Schema.String),
  /** Idle auto-pause window (30m to 7d), or off. */
  autoPause: Schema.optional(Schema.String),
  /** Hard pause deadline from now: 4h, 2d. */
  ttl: Schema.optional(Schema.String),
  /** A saved Prized environment to apply at first boot. */
  environment: Schema.optional(Schema.String),
  region: Schema.optional(Schema.String),
  /** Agents whose sign-in is handed to the box, with gh. Default: claude. */
  agents: Schema.optional(Schema.Array(Schema.String)),
  /** owner/repo or a git URL to clone onto the box and register as a project. */
  repo: Schema.optional(Schema.String),
  /** With `repo`: start a thread on the box with this prompt. */
  prompt: Schema.optional(Schema.String),
  /** Model for that thread. Default: claude-opus-5-5. */
  model: Schema.optional(Schema.String),
});

const boxFlags = (input: typeof Payload.Type) => {
  const flags: string[] = [];
  const add = (flag: string, value: string | undefined) => {
    if (value !== undefined && value !== "") flags.push(flag, value);
  };
  add("--tier", input.tier);
  add("--auto-pause", input.autoPause);
  add("--ttl", input.ttl);
  add("--environment", input.environment);
  add("--region", input.region);
  return flags;
};

export default T3.workflow(
  "prized-box",
  { version: 2, payload: Payload },
  (input) =>
    Effect.gen(function* () {
      const name = input.name;
      yield* T3.title(`prized box ${name}`);
      yield* T3.tags(["prized"]);

      yield* T3.step("create", { returns: Schema.String }, sh("create", name, ...boxFlags(input)));
      const agents = (input.agents ?? ["claude"]).flatMap((agent) => ["--agent", agent]);
      yield* T3.step("setup", { returns: Schema.String }, sh("setup", name, ...agents));
      yield* T3.step("install", { returns: Schema.String }, sh("install", name));
      const port = yield* T3.step("tunnel", { returns: Schema.String }, sh("tunnel", name));
      const environmentId = yield* T3.step("link", { returns: Schema.String }, sh("link", name));
      // Each peer's result is reported, not fatal: an offline machine can attach later with
      // `prized-t3.sh attach NAME` there, or a re-run of this step.
      const peers = JSON.parse(
        yield* T3.step("peers", { returns: Schema.String }, sh("peers-attach", name)),
      );
      const linked = { box: name, port: Number(port), environmentId, peers };

      if (input.repo === undefined) return linked;

      const project = yield* T3.step("clone", { returns: Schema.String }, sh("clone", name, input.repo));
      if (input.prompt === undefined) return { ...linked, project };

      const kickoff = yield* T3.agent.try("kickoff", {
        brief: input.prompt,
        environment: environmentId,
        project,
        title: input.prompt.slice(0, 60),
        model: { instanceId: "claudeAgent", model: input.model ?? "claude-opus-5-5" },
      });
      return { ...linked, project, kickoff };
    }),
);
