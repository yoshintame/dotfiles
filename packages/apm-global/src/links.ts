import {
	lstat,
	mkdir,
	readFile,
	readlink,
	realpath,
	rename,
	rm,
	symlink,
	writeFile,
} from 'node:fs/promises'
import { dirname, join, resolve } from 'node:path'

const names = ['apm.yml', 'apm.lock.yaml'] as const

async function pathExists(path: string) {
	try {
		await lstat(path)
		return true
	} catch (error) {
		if ((error as NodeJS.ErrnoException).code === 'ENOENT') return false
		throw error
	}
}

async function resolvesTo(path: string, expected: string) {
	try {
		return resolve(await realpath(path)) === resolve(await realpath(expected))
	} catch (error) {
		if ((error as NodeJS.ErrnoException).code === 'ENOENT') return false
		throw error
	}
}

async function writeAtomically(path: string, contents: Uint8Array) {
	await mkdir(dirname(path), { recursive: true })
	const temporary = `${path}.apm-${process.pid}-${crypto.randomUUID()}`
	try {
		await writeFile(temporary, contents)
		await rename(temporary, path)
	} finally {
		await rm(temporary, { force: true })
	}
}

async function persistReplacement(
	liveDirectory: string,
	canonicalDirectory: string,
	name: (typeof names)[number],
) {
	const live = join(liveDirectory, name)
	const canonical = join(canonicalDirectory, name)
	if (await resolvesTo(live, canonical)) return false
	if (await pathExists(live)) {
		const contents = await readFile(live)
		Bun.YAML.parse(new TextDecoder().decode(contents))
		await writeAtomically(canonical, contents)
	}
	return true
}

export function harnessManifestDirectory() {
	const harness = Bun.env.AGENT_HARNESS
	if (!harness) throw new Error('AGENT_HARNESS must point at the agent-harness clone')
	return join(harness, 'shared/apm')
}

export async function prepareGlobalInstall(home: string, dotfiles: string) {
	const liveDirectory = join(home, '.apm')
	const canonicalDirectory = harnessManifestDirectory()
	const lock = join(liveDirectory, 'apm.lock.yaml')
	const saved = `${lock}.apm-link`
	if (await pathExists(saved)) {
		throw new Error(`APM install in progress or interrupted: ${saved}`)
	}
	if (!(await pathExists(lock)) || !(await lstat(lock)).isSymbolicLink()) {
		return () => repairLinks(home, dotfiles)
	}
	if (!(await resolvesTo(lock, join(canonicalDirectory, 'apm.lock.yaml')))) {
		throw new Error(`Unexpected global APM lock target: ${lock}`)
	}
	await symlink(await readlink(lock), saved)
	try {
		await writeAtomically(lock, await readFile(lock))
	} catch (error) {
		await rm(saved, { force: true })
		throw error
	}
	return async () => {
		await persistReplacement(liveDirectory, canonicalDirectory, 'apm.lock.yaml')
		await rename(saved, lock)
		await repairLinks(home, dotfiles)
	}
}

async function repairLinks(home: string, dotfiles: string) {
	const liveDirectory = join(home, '.apm')
	const canonicalDirectory = harnessManifestDirectory()
	const needsRelink = (
		await Promise.all(
			names.map((name) =>
				persistReplacement(liveDirectory, canonicalDirectory, name),
			),
		)
	).some(Boolean)
	if (needsRelink) {
		await Promise.all(
			names.map((name) => rm(join(liveDirectory, name), { force: true })),
		)
		const relink = Bun.spawn(['mise', 'run', 'dot:link'], {
			cwd: dotfiles,
			stderr: 'inherit',
			stdin: 'inherit',
			stdout: 'inherit',
		})
		const exitCode = await relink.exited
		if (exitCode !== 0) throw new Error(`dot:link exited ${exitCode}`)
	}
	for (const name of names) {
		const live = join(liveDirectory, name)
		const canonical = join(canonicalDirectory, name)
		if (!(await resolvesTo(live, canonical))) {
			throw new Error(`${live} does not resolve to ${canonical}`)
		}
	}
}
