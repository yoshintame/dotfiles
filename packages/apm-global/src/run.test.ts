import { afterEach, describe, expect, test } from 'bun:test'
import {
	chmod,
	lstat,
	mkdtemp,
	mkdir,
	readFile,
	readlink,
	rm,
	symlink,
	writeFile,
} from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

const roots: string[] = []
const runner = join(import.meta.dir, 'run.ts')

afterEach(async () => {
	await Promise.all(
		roots.splice(0).map((root) => rm(root, { force: true, recursive: true })),
	)
})

async function fixture(mode: 'success' | 'failure' | 'interrupt') {
	const root = await mkdtemp(join(tmpdir(), 'apm-global-'))
	roots.push(root)
	const home = join(root, 'home')
	const dotfiles = join(root, 'dotfiles')
	const harness = join(root, 'agent-harness')
	const live = join(home, '.apm')
	const canonical = join(harness, 'shared/apm')
	const bin = join(root, 'bin')
	await Promise.all([
		mkdir(live, { recursive: true }),
		mkdir(dotfiles, { recursive: true }),
		mkdir(canonical, { recursive: true }),
		mkdir(bin),
	])
	await writeFile(join(canonical, 'apm.yml'), 'name: prod\n')
	await writeFile(join(canonical, 'apm.lock.yaml'), 'version: prod\n')
	await symlink(join(canonical, 'apm.yml'), join(live, 'apm.yml'))
	await symlink(join(canonical, 'apm.lock.yaml'), join(live, 'apm.lock.yaml'))
	await writeFile(
		join(bin, 'apm'),
		[
			'#!/bin/sh',
			`printf '%s\\n' "$@" > "${join(root, 'apm-args')}"`,
			'rm "$HOME/.apm/apm.lock.yaml"',
			'printf "version: next\\n" > "$HOME/.apm/apm.lock.yaml"',
			'rm "$HOME/.apm/apm.yml"',
			'printf "name: next\\n" > "$HOME/.apm/apm.yml"',
			mode === 'interrupt' ? `touch "${join(root, 'ready')}"` : '',
			mode === 'interrupt' ? "trap 'exit 143' TERM" : '',
			mode === 'interrupt' ? 'while :; do sleep 1; done' : '',
			mode === 'failure' ? 'exit 17' : 'exit 0',
		].join('\n'),
	)
	await writeFile(
		join(bin, 'mise'),
		[
			'#!/bin/sh',
			`ln -s "${join(canonical, 'apm.yml')}" "${join(live, 'apm.yml')}"`,
			`ln -s "${join(canonical, 'apm.lock.yaml')}" "${join(live, 'apm.lock.yaml')}"`,
		].join('\n'),
	)
	await Promise.all([
		chmod(join(bin, 'apm'), 0o755),
		chmod(join(bin, 'mise'), 0o755),
	])
	return { bin, canonical, dotfiles, harness, home, live, root }
}

async function runFixture(mode: 'success' | 'failure') {
	const paths = await fixture(mode)
	const process = Bun.spawn(['bun', runner, 'install', '-g'], {
		cwd: paths.root,
		env: {
			...Bun.env,
			DOTFILES: paths.dotfiles,
			AGENT_HARNESS: paths.harness,
			HOME: paths.home,
			PATH: `${paths.bin}:${Bun.env.PATH}`,
		},
		stderr: 'pipe',
		stdout: 'pipe',
	})
	return {
		paths,
		process,
		stderr: await new Response(process.stderr).text(),
		stdout: await new Response(process.stdout).text(),
	}
}

async function runArgs(argv: string[]) {
	const paths = await fixture('success')
	const process = Bun.spawn(['bun', runner, ...argv], {
		cwd: paths.root,
		env: {
			...Bun.env,
			DOTFILES: paths.dotfiles,
			AGENT_HARNESS: paths.harness,
			HOME: paths.home,
			PATH: `${paths.bin}:${Bun.env.PATH}`,
		},
		stderr: 'pipe',
		stdout: 'pipe',
	})
	await process.exited
	const recorded = await readFile(join(paths.root, 'apm-args'), 'utf8')
	return recorded.split('\n').filter(Boolean)
}

async function expectRepaired(paths: Awaited<ReturnType<typeof fixture>>) {
	expect(await readFile(join(paths.canonical, 'apm.yml'), 'utf8')).toBe(
		'name: next\n',
	)
	expect(await readFile(join(paths.canonical, 'apm.lock.yaml'), 'utf8')).toBe(
		'version: next\n',
	)
	expect((await lstat(join(paths.live, 'apm.yml'))).isSymbolicLink()).toBeTrue()
	expect(
		(await lstat(join(paths.live, 'apm.lock.yaml'))).isSymbolicLink(),
	).toBeTrue()
	expect(await readlink(join(paths.live, 'apm.yml'))).toBe(
		join(paths.canonical, 'apm.yml'),
	)
	expect(await readlink(join(paths.live, 'apm.lock.yaml'))).toBe(
		join(paths.canonical, 'apm.lock.yaml'),
	)
}

describe('global APM wrapper', () => {
	test.each(['run.ts', 'mcp-install.ts'])(
		'%s supplies a regular lock and restores its original link',
		async (script) => {
			const paths = await fixture('success')
			const lock = join(paths.live, 'apm.lock.yaml')
			const original = await readlink(lock)
			await writeFile(join(paths.bin, 'sops'), '#!/bin/sh\necho "{}"\n', {
				mode: 0o755,
			})
			await writeFile(join(paths.bin, 'mise'), '#!/bin/sh\nexit 19\n')
			await writeFile(
				join(paths.bin, 'apm'),
				[
					'#!/bin/sh',
					`test ! -L "${lock}" || exit 21`,
					`grep -qx 'version: prod' "${lock}" || exit 22`,
					`echo 'version: next' > "${lock}"`,
				].join('\n'),
			)
			const child = Bun.spawn(['bun', join(import.meta.dir, script), 'install'], {
				cwd: paths.root,
				env: {
					...Bun.env,
					DOTFILES: paths.dotfiles,
					AGENT_HARNESS: paths.harness,
					HOME: paths.home,
					CODEX_HOME: join(paths.home, '.codex'),
					PATH: `${paths.bin}:${Bun.env.PATH}`,
				},
			})
			expect(await child.exited).toBe(0)
			expect(await readlink(lock)).toBe(original)
			expect(await readFile(lock, 'utf8')).toBe('version: next\n')
		},
	)

	test('persists replaced files and restores both canonical links', async () => {
		const { paths, process, stderr } = await runFixture('success')
		expect(stderr).toBe('')
		expect(await process.exited).toBe(0)
		await expectRepaired(paths)
	})

	test('repairs links while preserving the APM failure status', async () => {
		const { paths, process, stderr } = await runFixture('failure')
		expect(stderr).toBe('')
		expect(await process.exited).toBe(17)
		await expectRepaired(paths)
	})

	test('forces --global on mutating commands that omit it', async () => {
		expect(await runArgs(['install'])).toEqual(['install', '--global'])
		expect(await runArgs(['update', 'yoshintame/agent-skills'])).toEqual([
			'update',
			'--global',
			'yoshintame/agent-skills',
		])
	})

	test('does not duplicate an explicit global flag', async () => {
		expect(await runArgs(['install', '-g'])).toEqual(['install', '-g'])
		expect(await runArgs(['update', '--global'])).toEqual(['update', '--global'])
	})

	test('leaves non-mutating commands untouched', async () => {
		expect(await runArgs(['list'])).toEqual(['list'])
		expect(await runArgs(['audit', '--ci'])).toEqual(['audit', '--ci'])
	})

	test('repairs links after interruption', async () => {
		const paths = await fixture('interrupt')
		const process = Bun.spawn(['bun', runner, 'install', '-g'], {
			cwd: paths.root,
			env: {
				...Bun.env,
				DOTFILES: paths.dotfiles,
				AGENT_HARNESS: paths.harness,
				HOME: paths.home,
				PATH: `${paths.bin}:${Bun.env.PATH}`,
			},
			stderr: 'pipe',
			stdout: 'pipe',
		})
		await Bun.file(join(paths.root, 'ready'))
			.exists()
			.then(async (ready) => {
				while (!ready) {
					await Bun.sleep(10)
					ready = await Bun.file(join(paths.root, 'ready')).exists()
				}
			})
		process.kill('SIGTERM')
		expect(await process.exited).toBe(143)
		await expectRepaired(paths)
	})
})
