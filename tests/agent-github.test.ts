import { afterAll, beforeAll, expect, setDefaultTimeout, test } from 'bun:test'
import { chmodSync, cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, realpathSync, rmSync, statSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'

const ROOT = join(import.meta.dir, '..')
const MODULE = 'modules/home/agent-github'
const SIGNERS = 'modules/home/git/config/allowed_signers'
const OWNERS = ['personal contents=write&actions=write', 'work-alpha contents=write', 'work-beta contents=write', 'work-gamma contents=write']
const TOKENS = { personal: 'github_pat_personal1', alpha: 'github_pat_alpha1', beta: 'github_pat_beta1', rotated: 'github_pat_alpha2' }

setDefaultTimeout(180_000)

let sandbox: string
let home: string
let repo: string
let env: Record<string, string>
let first: ReturnType<typeof run>

beforeAll(() => {
  sandbox = realpathSync(mkdtempSync(join(tmpdir(), 'agent-github-')))
  home = join(sandbox, 'home')
  repo = join(sandbox, 'dotfiles')
  const shims = join(sandbox, 'shims')
  const temporary = join(sandbox, 'tmp')
  for (const directory of [home, shims, temporary]) mkdirSync(directory)
  cpSync(join(ROOT, MODULE), join(repo, MODULE), { recursive: true })
  cpSync(join(ROOT, 'tasks/dot/agent-github.sh'), join(repo, 'tasks/dot/agent-github.sh'))
  rmSync(join(repo, MODULE, 'secrets.yaml'), { force: true })
  cpSync(join(ROOT, SIGNERS), join(repo, SIGNERS))

  for (const tool of ['sops', 'jq', 'awk', 'ssh-keygen', 'cut'])
    write(join(shims, tool), `#!/bin/bash\nprintf '%s\\n' "$*" >> ${sandbox}/argv\nexec ${Bun.which(tool)} "$@"\n`, 0o755)
  write(
    join(shims, 'curl'),
    `#!/bin/bash
printf '%s\\n' "$*" >> ${sandbox}/argv
case "$(cat)" in
  *'Bearer github_pat_personal'*) echo '[{"owner":{"login":"Personal"}}]' ;;
  *'Bearer github_pat_alpha'*) echo '[{"owner":{"login":"work-alpha"}}]' ;;
  *'Bearer github_pat_beta'*) echo '[]' ;;
  *) echo '{"message":"Bad credentials"}' ;;
esac
`,
    0o755,
  )
  env = {
    HOME: home,
    PATH: `${shims}:${process.env.PATH}`,
    TMPDIR: temporary,
    SOPS_AGE_KEY_FILE: join(sandbox, 'age.txt'),
    GIT_CONFIG_NOSYSTEM: '1',
    GIT_CONFIG_GLOBAL: join(home, 'agent.gitconfig'),
    GIT_TERMINAL_PROMPT: '0',
  }
  run(['age-keygen', '-o', join(sandbox, 'age.txt')])
  const recipient = run(['age-keygen', '-y', join(sandbox, 'age.txt')]).out.trim()
  write(join(repo, '.sops.yaml'), `creation_rules:\n  - path_regex: secrets\\.yaml$\n    age: ${recipient}\n`)
  exclude('')

  cpSync(join(ROOT, 'modules/home/git/config/config'), join(home, '.config/git/config'))
  write(
    join(home, '.local/bin/git-credential-github-ro'),
    `#!/bin/sh\necho "$1" >> ${sandbox}/keychain\n[ "$1" != get ] || printf 'username=x\\npassword=keychain\\n'\n`,
    0o755,
  )
  write(join(home, '.gitconfig.local'), '[includeIf "hasconfig:remote.*.url:*github.com?work-beta/**"]\n\tpath = ~/work-beta.gitconfig\n')
  write(join(home, 'work-beta.gitconfig'), '[user]\n\temail = agent@work-beta.example\n[commit]\n\tgpgsign = false\n')
  write(
    join(home, 'agent.gitconfig'),
    '[include]\n\tpath = ~/.config/git/config\n[commit]\n\tgpgsign = false\n[tag]\n\tgpgsign = false\n[include]\n\tpath = ~/.config/agent-github/gitconfig\n',
  )
  first = setup(TOKENS.personal, 'ghp_classic', 'github_pat_expired', TOKENS.personal, TOKENS.alpha, TOKENS.beta, '')
})

afterAll(() => {
  rmSync(sandbox, { recursive: true, force: true })
})

function write(path: string, content: string, mode = 0o600): void {
  mkdirSync(dirname(path), { recursive: true })
  writeFileSync(path, content)
  chmodSync(path, mode)
}

function run(command: string[], input = '', cwd = repo) {
  const { exitCode, stdout, stderr } = Bun.spawnSync(command, { cwd, env, stdin: Buffer.from(input) })
  return { code: exitCode, out: stdout.toString(), err: stderr.toString() }
}

function exclude(repositories: string, listed = OWNERS): void {
  const owners = `${MODULE}/owners.secrets.yaml`
  const plain = JSON.stringify({ OWNERS: `${listed.join('\n')}\n`, EXCLUDED: repositories })
  write(join(repo, owners), run(['sops', 'encrypt', '--filename-override', owners, '--input-type', 'json', '--output-type', 'yaml', '/dev/stdin'], plain).out)
}

function setup(...answers: string[]) {
  return run(['tasks/dot/agent-github.sh'], answers.map((answer) => `${answer}\n`).join(''))
}

function secrets(): Record<string, string> {
  return JSON.parse(run(['sops', 'decrypt', '--output-type', 'json', `${MODULE}/secrets.yaml`]).out)
}

function render(): void {
  const values = secrets()
  for (const name of ['excluded', 'gitconfig', 'signing-key', 'tokens']) {
    const template = readFileSync(join(repo, MODULE, `config/${name}.tmpl`), 'utf8')
    write(join(home, '.config/agent-github', name), template.replace(/~\{\{(\w+)\}\}/g, (_, key) => values[key]!))
  }
  for (const name of ['credential-helper', 'pre-push']) cpSync(join(repo, MODULE, 'bin', name), join(home, '.config/agent-github', name))
}

function evaluate() {
  const expression = `
    let
      flake = builtins.getFlake "git+file://${ROOT}";
      inherit (flake.inputs) nixpkgs home-manager sops-nix nix-stencil nix-link;
      home = home-manager.lib.homeManagerConfiguration {
        pkgs = nixpkgs.legacyPackages.\${builtins.currentSystem};
        extraSpecialArgs.myLib = import ${ROOT}/lib { inherit (nixpkgs) lib; };
        modules = [
          sops-nix.homeManagerModules.sops
          nix-stencil.homeManagerModules.default
          nix-link.homeManagerModules.default
          ${join(repo, MODULE)}
          {
            home = { username = "test"; homeDirectory = "${home}"; stateVersion = "25.05"; };
            my.agent-github.enable = true;
            stencil.enable = true;
            sops.age.keyFile = "${join(sandbox, 'age.txt')}";
            nixLink.roots.dotfiles.live = "${repo}";
          }
        ];
      };
    in
    assert builtins.length (builtins.attrNames home.config.stencil.files) == 4;
    home.activationPackage.drvPath`
  const { code, out, err } = run(['nix', 'eval', '--impure', '--raw', '--expr', expression])
  return { code, out, failed: err.match(/^ *- .*/gm) }
}

function git(cwd: string, ...args: string[]) {
  const { code, out, err } = run(['git', '-C', cwd, ...args])
  return { code, out: out.trim(), err: err.trim() }
}

function clone(url: string): string {
  const path = mkdtempSync(join(sandbox, 'clone-'))
  git(path, 'init', '-q')
  git(path, 'remote', 'add', 'origin', url)
  return path
}

function state(owner: string) {
  const urls = [`git@github.com:${owner}/app.git`, `ssh://git@github.com/${owner}/app.git`, `https://github.com/${owner}/app.git`, `gh:${owner}/app.git`]
  const paths = urls.map(clone)
  const [path] = paths as [string]
  const answer = run(['git', '-C', path, 'credential', 'fill'], `url=https://github.com/${owner}/app.git\n\n`).out.match(/password=(.*)/)?.[1]
  git(path, 'commit', '-q', '--allow-empty', '-m', 'test')
  return {
    fetch: paths.map((each) => git(each, 'remote', 'get-url', 'origin').out),
    push: paths.map((each) => git(each, 'remote', 'get-url', '--push', 'origin').out),
    answer,
    signed: git(path, 'cat-file', 'commit', 'HEAD').out.includes('gpgsig'),
    work: git(path, 'log', '-1', '--format=%ae').out === 'agent@work-beta.example',
  }
}

const https = (owner: string) => `https://github.com/${owner}/app.git`
const ssh = (owner: string) => `git@github.com:${owner}/app.git`
const sshUrl = (owner: string) => `ssh://git@github.com/${owner}/app.git`

test('the first run stores everything encrypted and shows only links and the public key', () => {
  expect(first.code).toBe(0)
  expect(first.out).toContain(
    'https://github.com/settings/personal-access-tokens/new?name=agents-personal&target_name=personal&expires_in=365&contents=write&actions=write\n',
  )
  expect(first.out).toMatch(/\nssh-ed25519 \S+( agents)?\n/)
  expect(first.err.split('\n').filter((line) => line && !line.startsWith('Token'))).toEqual([
    'This is not a fine-grained token',
    'GitHub did not accept this token',
    'This token belongs to another owner, not work-alpha',
    'Saved, but the token sees no private repositories, so its owner is not confirmed',
  ])
  expect(first.out).toContain(`${MODULE}/secrets.yaml and the public key to ${SIGNERS}.`)
  const file = readFileSync(join(repo, MODULE, 'secrets.yaml'), 'utf8')
  const everything = [first.out, first.err, file, readFileSync(join(sandbox, 'argv'), 'utf8')].join('\n')
  expect(everything).not.toMatch(/github_pat_[a-z]|ghp_|BEGIN OPENSSH/)
  expect(file).not.toMatch(/personal|work-/)
  expect(readdirSync(env.TMPDIR!)).toEqual([])
  expect(Object.keys(secrets())).toEqual(['SIGNING_KEY', 'TOKENS', 'OWNER_SECTIONS', 'EXCLUDED_SECTIONS'])
})

test('Home Manager accepts the file when the exclusion list is empty, and when no token is given', () => {
  expect(evaluate()).toEqual({ code: 0, out: expect.stringMatching(/^\/nix\/store\/.*drv$/), failed: null })
  const file = join(repo, MODULE, 'secrets.yaml')
  const signers = readFileSync(join(repo, SIGNERS))
  const saved = readFileSync(file)
  rmSync(file)
  expect(setup('', '', '', '').code).toBe(0)
  expect(evaluate()).toEqual({ code: 0, out: expect.stringMatching(/^\/nix\/store\/.*drv$/), failed: null })
  writeFileSync(file, saved)
  writeFileSync(join(repo, SIGNERS), signers)
})

test('without the rendered file agents keep the SSH push address and do not sign', () => {
  expect(existsSync(join(home, '.config/agent-github'))).toBe(false)
  for (const owner of ['personal', 'work-alpha', 'work-beta', 'work-gamma', 'stranger'])
    expect(state(owner)).toEqual({
      fetch: [https(owner), sshUrl(owner), https(owner), ssh(owner)],
      push: [ssh(owner), sshUrl(owner), ssh(owner), ssh(owner)],
      answer: 'keychain',
      signed: false,
      work: owner === 'work-beta',
    })
})

test('with the rendered file covered owners use HTTPS with their token and the work config keeps its identity', () => {
  render()
  const tokens = { personal: TOKENS.personal, 'work-alpha': TOKENS.alpha, 'work-beta': TOKENS.beta }
  for (const [owner, answer] of Object.entries(tokens))
    expect(state(owner)).toEqual({
      fetch: Array(4).fill(https(owner)),
      push: Array(4).fill(https(owner)),
      answer,
      signed: owner !== 'work-beta',
      work: owner === 'work-beta',
    })
  for (const owner of ['work-gamma', 'stranger', 'personal-other'])
    expect(state(owner)).toEqual({
      fetch: [https(owner), sshUrl(owner), https(owner), ssh(owner)],
      push: [ssh(owner), sshUrl(owner), ssh(owner), ssh(owner)],
      answer: 'keychain',
      signed: true,
      work: false,
    })
})

test('Git recognises the agent signature through allowed_signers', () => {
  const path = clone(https('personal'))
  git(path, 'commit', '-q', '--allow-empty', '-m', 'test')
  const verify = git(path, '-c', `gpg.ssh.allowedSignersFile=${join(repo, SIGNERS)}`, 'log', '-1', '--format=%G? %GS %ae')
  const [status, signer, author] = verify.out.split(' ')
  expect({ status, same: signer === author }).toEqual({ status: 'G', same: true })
})

test('a plain tag stays lightweight and needs no message', () => {
  const path = clone(https('personal'))
  git(path, 'commit', '-q', '--allow-empty', '-m', 'test')
  expect(git(path, 'tag', 'v1')).toEqual({ code: 0, out: '', err: '' })
  expect(git(path, 'cat-file', '-t', 'v1').out).toBe('commit')
})

test('the helper only reads, and the Keychain helper does not see the tokens', () => {
  rmSync(join(sandbox, 'keychain'), { force: true })
  const tokens = join(home, '.config/agent-github/tokens')
  const before = readFileSync(tokens, 'utf8')
  for (const action of ['approve', 'reject'])
    expect(run(['git', 'credential', action], `url=${https('personal')}\nusername=x\npassword=y\n\n`).code).toBe(0)
  expect(readFileSync(tokens, 'utf8')).toBe(before)
  expect(existsSync(join(sandbox, 'keychain'))).toBe(false)
  for (const action of ['store', 'erase'])
    expect(run([join(home, '.config/agent-github/credential-helper'), action], 'path=personal/app.git\n').out).toBe('')
})

test('pre-push refuses a forced or deleted main and keeps the hooks of the repository', () => {
  const remote = join(sandbox, 'remote.git')
  run(['git', 'init', '-q', '--bare', remote])
  run(['git', '-C', remote, 'config', 'receive.denyDeleteCurrent', 'ignore'])
  const path = clone(remote)
  write(join(path, '.git/hooks/pre-push'), `#!/bin/sh\necho ran >> ${sandbox}/repo-hook\n`, 0o755)
  const push = (...args: string[]) => git(path, 'push', '-q', 'origin', ...args)
  for (const message of ['one', 'two']) git(path, 'commit', '-q', '--allow-empty', '-m', message)
  expect(push('HEAD:main', 'HEAD:topic').code).toBe(0)
  git(path, 'commit', '-q', '--amend', '--allow-empty', '-m', 'rewritten')
  for (const args of [['--force', 'HEAD:main'], ['--delete', 'main']]) {
    const refused = push(...args)
    expect(refused.code).toBe(1)
    expect(refused.err).toContain('agent-github: refusing to delete or force-push refs/heads/main')
  }
  expect(push('--force', 'HEAD:topic').code).toBe(0)
  expect(push('--delete', 'topic').code).toBe(0)
  expect(readFileSync(join(sandbox, 'repo-hook'), 'utf8')).toContain('ran')
})

const tokens = (values: Record<string, string>) => values.TOKENS!.trim().split('\n').sort()

test('a second run replaces only the chosen value', () => {
  const before = secrets()
  expect(setup('3', TOKENS.rotated).code).toBe(0)
  const rotated = secrets()
  expect(rotated.SIGNING_KEY).toBe(before.SIGNING_KEY!)
  expect(tokens(rotated)).toEqual([`personal ${TOKENS.personal}`, `work-alpha ${TOKENS.rotated}`, `work-beta ${TOKENS.beta}`])

  const signers = () => readFileSync(join(repo, SIGNERS), 'utf8').trimEnd().split('\n')
  const previous = signers()
  expect(previous.filter((line) => line.endsWith(' agents'))).toHaveLength(1)
  expect(setup('1').code).toBe(0)
  expect(signers().slice(0, -1)).toEqual(previous)
  expect(signers().at(-1)).toMatch(/ agents$/)
  expect(signers().at(-1)).not.toBe(previous.at(-1)!)
  const renewed = secrets()
  expect(renewed.SIGNING_KEY).not.toBe(before.SIGNING_KEY!)
  expect(renewed.TOKENS).toBe(rotated.TOKENS!)
  expect(renewed.OWNER_SECTIONS).toBe(rotated.OWNER_SECTIONS!)
  expect(readFileSync(join(sandbox, 'argv'), 'utf8')).not.toMatch(/github_pat_[a-z]|BEGIN OPENSSH/)
  expect(readdirSync(env.TMPDIR!)).toEqual([])
})

test('an excluded repository keeps SSH in every address form and gets no token, its neighbours are covered', () => {
  const before = secrets()
  exclude('work-alpha/live\n')
  expect(setup('6').code).toBe(0)
  const applied = secrets()
  expect(applied.SIGNING_KEY).toBe(before.SIGNING_KEY!)
  expect(tokens(applied)).toEqual([...tokens(before), 'work-alpha/live'].sort())
  expect(evaluate()).toEqual({ code: 0, out: expect.stringMatching(/^\/nix\/store\/.*drv$/), failed: null })
  render()
  const urls = (name: string) =>
    ['git@github.com:', 'ssh://git@github.com/', 'https://github.com/', 'gh:'].map((form) => {
      const path = clone(`${form}work-alpha/${name}`)
      return [git(path, 'remote', 'get-url', 'origin').out, git(path, 'remote', 'get-url', '--push', 'origin').out]
    })
  for (const name of ['live', 'live.git']) expect(urls(name)).toEqual(Array(4).fill(Array(2).fill(`git@github.com:work-alpha/${name}`)))
  for (const name of ['live-docs', 'live-docs.git', 'app'])
    expect(urls(name)).toEqual(Array(4).fill(Array(2).fill(`https://github.com/work-alpha/${name}`)))

  const helper = join(home, '.config/agent-github/credential-helper')
  for (const path of ['work-alpha/live', 'Work-Alpha/live.git', 'work-alpha/live/pull/1'])
    expect(run([helper, 'get'], `path=${path}\n`)).toEqual({
      code: 1,
      out: 'quit=1\n',
      err: 'agent-github: work-alpha/live is excluded from the GitHub tokens, use git@github.com:work-alpha/live.git\n',
    })
  expect(run([helper, 'get'], 'path=work-alpha/live-docs.git\n').out).toBe(`username=x-access-token\npassword=${TOKENS.rotated}\n`)
})

test('applying the list drops the token of an owner who is no longer there, and lifts an exclusion', () => {
  const before = secrets()
  const signers = readFileSync(join(repo, SIGNERS), 'utf8')
  exclude('', OWNERS.slice(0, 2))
  expect(setup('4').code).toBe(0)
  expect(readFileSync(join(repo, SIGNERS), 'utf8')).toBe(signers)
  const applied = secrets()
  expect(applied.SIGNING_KEY).toBe(before.SIGNING_KEY!)
  expect(tokens(applied)).toEqual([`personal ${TOKENS.personal}`, `work-alpha ${TOKENS.rotated}`])
  expect(`${applied.OWNER_SECTIONS}${applied.EXCLUDED_SECTIONS}`).not.toMatch(/work-beta|live/)
})

test('an interrupted run changes nothing', () => {
  const file = join(repo, MODULE, 'secrets.yaml')
  const before = readFileSync(file, 'utf8')
  expect(setup('2').code).not.toBe(0)
  expect(setup().code).not.toBe(0)
  expect(readFileSync(file, 'utf8')).toBe(before)
  expect(statSync(file).mode & 0o077).toBe(0)
})
