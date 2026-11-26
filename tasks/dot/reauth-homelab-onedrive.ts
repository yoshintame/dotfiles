#!/usr/bin/env -S bun --no-env-file --config=/dev/null
/**
 * Bootstrap the OneDrive rclone remote by running the OAuth flow once.
 *
 * Unlike every other rclone remote here, OneDrive is NOT managed by
 * programs.rclone: Microsoft rotates the refresh token on every use, while the
 * home-manager module rewrites rclone.conf wholesale on each activation. Storing
 * the token in SOPS would therefore hand back an aging value that breaks at the
 * first rebuild past its lifetime. So the token lives in its own config file that
 * rclone owns and nix never touches — see the decision note
 * `onedrive-token-outside-nix` in the Obsidian vault.
 *
 * Consequence, and the reason this script exists: a fresh host needs one
 * interactive browser authorization. Idempotent — exits early if the remote works.
 */

import { createHash, randomBytes } from "node:crypto";
import { existsSync, mkdirSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import path from "node:path";

import { defineCommand, runMain } from "citty";
import { $ } from "dax-sh";
import { z } from "zod";

// Public client ID of the "rclone-backup" Azure app registration. Not a secret:
// it travels in the clear in every authorization request. The app is a public
// client, so it has no usable client secret — PKCE authenticates the exchange.
const CLIENT_ID = "28321fbb-d634-4284-a108-0a46f4c6af0d";

const HOST = "root@lasthaze-homelab";
const BOX_CONFIG = "/var/lib/restic-hub-jobs/rclone-onedrive.conf";
const BOX_RCLONE_UNIT = "restic-hub-onedrive-copy.service";
const LOCAL_RCLONE = "/etc/profiles/per-user/yoshintame/bin/rclone";
const REDIRECT = "http://localhost:53682/";
const PORT = 53682;
const SCOPE = "Files.ReadWrite.All offline_access User.Read";
const AUTHORITY = "https://login.microsoftonline.com/common/oauth2/v2.0";

const Token = z.object({
  access_token: z.string().min(1),
  refresh_token: z.string().min(1),
  token_type: z.string().default("Bearer"),
  expires_in: z.coerce.number().int().positive().max(86_400).default(3600),
});
type Token = z.infer<typeof Token>;

const Drive = z.object({
  id: z.string().regex(/^[A-Za-z0-9!._-]+$/),
  driveType: z.enum(["personal", "business", "documentLibrary"]).default("personal"),
});
type Drive = z.infer<typeof Drive>;

type Callback = { code: string } | { error: string };

function die(message: string): never {
  console.error(message);
  process.exit(1);
}

function usageError(message: string): never {
  console.error(`reauth-homelab-onedrive: ${message} (see --help)`);
  process.exit(2);
}

async function parseResponse<T extends z.ZodType>(response: Response, schema: T, what: string): Promise<z.infer<T>> {
  const result = schema.safeParse(await response.json().catch(() => undefined));
  if (!result.success) die(`${what}: unexpected response\n${z.prettifyError(result.error)}`);
  return result.data;
}

async function onBox(script: string) {
  return await $`tailscale ssh ${HOST} bash -s`.stdinText(script).quiet().noThrow();
}

async function about(target: string | undefined) {
  if (target) {
    return await $`${LOCAL_RCLONE} --config ${target} about onedrive:`.quiet().noThrow();
  }
  return await onBox(
    `test -f ${BOX_CONFIG} || exit 1\n` +
      `export $(systemctl show -p Environment --value ${BOX_RCLONE_UNIT} | tr ' ' '\\n' | grep '^PATH=')\n` +
      `rclone --config ${BOX_CONFIG} about onedrive:\n`,
  );
}

async function alreadyWorking(target: string | undefined): Promise<boolean> {
  if (target && !existsSync(target)) return false;
  return (await about(target)).code === 0;
}

async function callback(state: string): Promise<Callback> {
  const { promise, resolve } = Promise.withResolvers<Callback>();
  const html = (body: string) => new Response(body, { headers: { "Content-Type": "text/html" } });
  const server = Bun.serve({
    hostname: "127.0.0.1",
    port: PORT,
    fetch(request) {
      if (request.method !== "GET") return new Response(null, { status: 405, headers: { Allow: "GET" } });
      const q = new URL(request.url).searchParams;
      if (q.get("state") !== state) return html("<h2>Waiting...</h2>");
      const code = q.get("code");
      const error = q.get("error");
      if (code) {
        resolve({ code });
        return html("<h2>Authorized. You can close this tab.</h2>");
      }
      if (error) {
        resolve({ error: (q.get("error_description") || error).replace(/[\p{Cc}\p{Cf}]/gu, "") });
        return html("<h2>Authorization failed, see terminal.</h2>");
      }
      return html("<h2>Waiting...</h2>");
    },
  });
  const timer = setTimeout(() => die("no authorization callback within 10 minutes"), 600_000);
  const result = await promise;
  clearTimeout(timer);
  await Bun.sleep(0);
  await server.stop(true);
  return result;
}

async function authorize(): Promise<Token> {
  const verifier = randomBytes(64).toString("base64url");
  const challenge = createHash("sha256").update(verifier).digest("base64url");
  const state = randomBytes(16).toString("base64url");

  const url = `${AUTHORITY}/authorize?${new URLSearchParams({
    client_id: CLIENT_ID,
    response_type: "code",
    redirect_uri: REDIRECT,
    response_mode: "query",
    scope: SCOPE,
    state,
    code_challenge: challenge,
    code_challenge_method: "S256",
    prompt: "select_account",
  })}`;

  console.log("Open this URL and sign in with the personal Microsoft account:\n");
  console.log(url, "\n");
  await $`open ${url}`.quiet().noThrow();

  const captured = await callback(state);

  if ("error" in captured) die(`authorization failed: ${captured.error}`);

  const response = await fetch(`${AUTHORITY}/token`, {
    method: "POST",
    body: new URLSearchParams({
      client_id: CLIENT_ID,
      grant_type: "authorization_code",
      code: captured.code,
      redirect_uri: REDIRECT,
      code_verifier: verifier,
      scope: SCOPE,
    }),
    signal: AbortSignal.timeout(60_000),
  });
  if (!response.ok) die(`token exchange failed: ${(await response.text()).slice(0, 500)}`);
  return await parseResponse(response, Token, "token exchange");
}

function rcloneConfig(token: Token, drive: Drive): string {
  const blob = JSON.stringify({
    access_token: token.access_token,
    token_type: token.token_type,
    refresh_token: token.refresh_token,
    expiry: new Date(Date.now() + token.expires_in * 1000).toISOString(),
  });
  return (
    "[onedrive]\n" +
    "type = onedrive\n" +
    `client_id = ${CLIENT_ID}\n` +
    `drive_id = ${drive.id}\n` +
    `drive_type = ${drive.driveType}\n` +
    `token = ${blob}\n`
  );
}

function writeLocal(target: string, conf: string): void {
  mkdirSync(path.dirname(target), { recursive: true, mode: 0o700 });
  const tmp = `${target}.${randomBytes(6).toString("hex")}.tmp`;
  try {
    writeFileSync(tmp, conf, { mode: 0o600, flag: "wx" });
    renameSync(tmp, target);
  } catch (error) {
    rmSync(tmp, { force: true });
    throw error;
  }
}

async function writeBox(conf: string): Promise<void> {
  const install =
    `install -d -m 0700 ${path.dirname(BOX_CONFIG)} && ` +
    `install -m 0600 /dev/stdin ${BOX_CONFIG}.new && ` +
    `mv -f ${BOX_CONFIG}.new ${BOX_CONFIG}`;
  const r = await $`tailscale ssh ${HOST} ${install}`.stdinText(conf).quiet().noThrow();
  if (r.code !== 0) die(`install on ${HOST} failed:\n${r.stderr}`);
}

async function writeConfig(token: Token, target: string | undefined): Promise<void> {
  const response = await fetch("https://graph.microsoft.com/v1.0/me/drive", {
    headers: { Authorization: `Bearer ${token.access_token}` },
    signal: AbortSignal.timeout(30_000),
  });
  if (!response.ok) die(`GET me/drive failed: ${response.status} ${(await response.text()).slice(0, 500)}`);
  const conf = rcloneConfig(token, await parseResponse(response, Drive, "GET me/drive"));

  if (target) {
    writeLocal(target, conf);
    console.log(`wrote ${target}`);
    return;
  }
  await writeBox(conf);
  console.log(`wrote ${HOST}:${BOX_CONFIG}`);
}

function resolveLocal(local: string): string {
  const expanded = local === "~" || local.startsWith("~/") ? homedir() + local.slice(1) : local;
  const base = process.env.MISE_TASK_NAME ? (process.env.MISE_ORIGINAL_CWD ?? process.cwd()) : process.cwd();
  return path.resolve(base, expanded);
}

const main = defineCommand({
  meta: {
    name: "reauth-homelab-onedrive",
    description: "Bootstrap the OneDrive rclone remote by running the OAuth flow once",
  },
  args: {
    local: {
      type: "string",
      valueHint: "PATH",
      description: `write the config to PATH on this machine instead of ${HOST}:${BOX_CONFIG}`,
    },
    force: {
      type: "boolean",
      description: "authorize again even if the current token still lists the drive",
    },
  },
  async run({ args }) {
    const unknown = Object.keys(args).filter((key) => !["_", "local", "force"].includes(key));
    if (unknown.length > 0) usageError(`unrecognized option: ${unknown.map((key) => `--${key}`).join(", ")}`);
    if (args._.length > 0) usageError(`unexpected argument: ${args._.join(" ")}`);
    if (
      args.local !== undefined &&
      (typeof args.local !== "string" || args.local === "" || args.local.startsWith("-"))
    ) {
      usageError("--local expects a PATH");
    }

    const target = args.local === undefined ? undefined : resolveLocal(args.local);
    const where = target ?? `${HOST}:${BOX_CONFIG}`;
    if (!target && !(await $.which("tailscale"))) die("tailscale is not in PATH: install it or pass --local PATH");
    if (!args.force && (await alreadyWorking(target))) {
      console.log(`${where} already authorized and reachable — nothing to do.`);
      return;
    }
    await writeConfig(await authorize(), target);
    const r = await about(target);
    if (r.code !== 0) die(`remote still unreachable:\n${r.stderr}`);
    console.log(r.stdout);
  },
});

await runMain(main);
