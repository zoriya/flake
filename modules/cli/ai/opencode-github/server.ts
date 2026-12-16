// opencode server side for GitHub pull requests. A PR is linked to a session in its metadata (`github.prs`):
// - `link_pr`: the agent links the PR it just created.
// - a watcher, shared by every location of the server, polls my PRs every minute:
//   - links my new PRs to the session whose agent workspace contains their head,
//   - wakes the session up when its PR fails CI or conflicts, once per head commit; the agent judges what to do,
//   - once merged: fetches, deletes the agent's workspace if nothing in it is left out of the PR (moving the session
//     to `default/`), moves default@ to trunk() if it's an empty commit on top of what's merged, then wakes the
//     session up for whatever is left to do.
import { execFile } from "node:child_process"
import { existsSync } from "node:fs"
import { rm } from "node:fs/promises"
import { promisify } from "node:util"

const exec = promisify(execFile)

// per linked url, the problems already told about, as `<head commit>:<problem>`.
type Prs = Record<string, { notified?: string[] }>

const jj = async (cwd: string, ...args: string[]) =>
	(await exec("@jj@", args, { cwd, timeout: 120_000, maxBuffer: 1 << 26 })).stdout.trim()

async function graphql(query: string) {
	// gh exits non-zero on partial errors (like an org's SAML), the data is still there.
	const { stdout } = await exec("@gh@", ["api", "graphql", "-f", `query=${query}`], {
		timeout: 60_000,
		maxBuffer: 1 << 26,
	}).catch((error) => ({ stdout: error.stdout as string }))
	const data = JSON.parse(stdout || "{}").data
	if (!data) throw new Error(`gh api graphql failed: ${stdout}`)
	return data
}

async function workspaces(cwd: string) {
	const list = await jj(cwd, "workspace", "list", "--ignore-working-copy", "-T", 'name ++ "\\t" ++ root ++ "\\n"')
	return list
		.split("\n")
		.filter(Boolean)
		.map((line) => {
			const [name, root] = line.split("\t")
			return { name, root }
		})
}

// the jj workspace rooted at `dir`, if any.
async function workspaceAt(dir: string) {
	if (!existsSync(dir)) return undefined
	return (await workspaces(dir).catch(() => [])).find((x) => x.root === dir)
}

// every top-level session that isn't archived, most recently updated first.
async function sessions(ctx: any) {
	let page = await ctx.session.list({ parentID: null, archived: false, limit: 200 })
	const all = [...page.data]
	while (page.cursor?.next && page.data.length) {
		page = await ctx.session.list({ cursor: page.cursor.next, limit: 200 })
		all.push(...page.data)
	}
	return all
}

const busy = (session: any) => (session.time.busy ?? 0) > (session.time.idle ?? 0)

const prsOf = (session: any): Prs => session.metadata?.github?.prs ?? {}

// read-modify-write on a fresh read, and keep the agent's instructions listing the linked PRs.
async function setPrs(ctx: any, sessionID: string, update: (prs: Prs) => Prs) {
	const session = await ctx.session.get({ sessionID })
	const prs = update(prsOf(session))
	await ctx.session.update({ sessionID, metadata: { ...session.metadata, github: { prs } } })
	const urls = Object.keys(prs)
	if (urls.length)
		await ctx.session.instructions.entry.put({
			sessionID,
			key: "github",
			value: `Pull requests linked to this session, you will be woken up when their CI fails, they get merge conflicts or they get merged: ${urls.join(" ")}`,
		})
	else await ctx.session.instructions.entry.remove({ sessionID, key: "github" }).catch(() => {})
}

const link = (ctx: any, sessionID: string, url: string) => setPrs(ctx, sessionID, (prs) => ({ ...prs, [url]: prs[url] ?? {} }))
const unlink = (ctx: any, sessionID: string, url: string) => setPrs(ctx, sessionID, ({ [url]: _, ...rest }) => rest)

// told on the agent's next turn, without waking it up.
const note = (ctx: any, sessionID: string, text: string) => ctx.session.synthetic({ sessionID, text, resume: false })

// my new PRs: link them to the most recent session whose agent workspace contains their head. Not when another
// working copy has it too: that's the human's work the workspace was started from.
async function autoLink(ctx: any, all: any[], prs: any[]) {
	if (!prs.length) return
	const heads = prs.map((pr) => `present(${pr.headRefOid})`).join(" | ")
	const seen = new Set<string>()
	for (const session of all) {
		const dir = session.location.directory
		if (seen.has(dir)) continue
		seen.add(dir)
		const workspace = await workspaceAt(dir)
		if (!workspace || workspace.name === "default" || workspace.name === "root") continue
		const found = await jj(dir, "log", "--ignore-working-copy", "--no-graph", "-r", `(${heads}) & ::@ ~ ::(working_copies() ~ @)`, "-T", 'commit_id ++ "\\n"').catch(() => "")
		for (const pr of prs.filter((pr) => found.includes(pr.headRefOid))) {
			await link(ctx, session.id, pr.url)
			await note(ctx, session.id, `${pr.url} was opened from this workspace, it is now linked to this session.`)
		}
	}
}

async function onOpen(ctx: any, session: any, pr: any) {
	const notified = prsOf(session)[pr.url]?.notified ?? []
	const problems = [
		pr.mergeable === "CONFLICTING" && { key: "conflict", text: `it has merge conflicts with \`${pr.baseRefName}\`` },
		["FAILURE", "ERROR"].includes(pr.commits.nodes[0]?.commit.statusCheckRollup?.state) && {
			key: "ci",
			text: `its checks fail (\`gh pr checks ${pr.url}\`)`,
		},
	].filter((x): x is { key: string; text: string } => !!x && !notified.includes(`${pr.headRefOid}:${x.key}`))
	if (!problems.length) return

	// saved first: a failure after this misses one wake-up rather than sending one every minute.
	await setPrs(ctx, session.id, (prs) =>
		prs[pr.url]
			? {
					...prs,
					[pr.url]: {
						notified: [
							...(prs[pr.url].notified ?? []).filter((x) => x.startsWith(pr.headRefOid)),
							...problems.map((x) => `${pr.headRefOid}:${x.key}`),
						],
					},
				}
			: prs,
	)
	await ctx.session.synthetic({
		sessionID: session.id,
		description: `${pr.url}: ${problems.map((x) => x.key).join(", ")}`,
		text: [
			`${pr.url} (branch \`${pr.headRefName}\` on ${pr.headRepository?.nameWithOwner}):`,
			...problems.map((x) => `- ${x.text}.`),
			"",
			"Judge whether to fix it, following your instructions on linked pull requests. If you do, force-push its branch.",
		].join("\n"),
		delivery: "queue",
	})
}

// fetch, delete the agent's workspace if nothing in it is left out of the PR (moving the session to default/), move
// default@ to trunk() if it's an empty commit on top of what's merged, then wake the agent up for what's left to do.
async function onMerged(ctx: any, session: any, pr: any) {
	if (busy(session)) return
	const dir = session.location.directory
	const workspace = await workspaceAt(dir)
	const main = workspace && (await workspaces(dir)).find((x) => x.name === "default")
	const notes = [`${pr.url} was merged.`]
	if (workspace && main) {
		// from default/: it snapshots the human's edits first, so default@ doesn't look empty below.
		await jj(main.root, "git", "fetch")

		if (workspace.name !== "default" && workspace.name !== "root") {
			await jj(dir, "util", "snapshot")
			const pending = await jj(dir, "log", "--ignore-working-copy", "--no-graph", "-r", `::@ ~ ::trunk() ~ ::present(${pr.headRefOid}) ~ (empty() & description(exact:""))`, "-T", 'change_id.shortest(8) ++ " " ++ description.first_line() ++ "\\n"')
			const others = (await sessions(ctx)).filter(
				(x: any) => x.id !== session.id && (x.location.directory === dir || x.location.directory.startsWith(`${dir}/`)),
			)
			if (pending) notes.push(`Kept the workspace ${dir}, it has work that isn't in the PR:\n${pending}`)
			else if (others.length) notes.push(`Kept the workspace ${dir}, other sessions use it.`)
			else {
				await jj(main.root, "workspace", "forget", workspace.name)
				await rm(dir, { recursive: true, force: true })
				await ctx.session.move({ sessionID: session.id, directory: main.root })
				notes.push(`Deleted the workspace ${dir}, everything in it was in the PR. Moved this session to ${main.root}.`)
			}
		}

		// never off the human's own work: only from an empty commit whose parent is already on trunk.
		const unused = await jj(main.root, "log", "--ignore-working-copy", "--no-graph", "-r", 'default@ & empty() & description(exact:"") & visible_heads() ~ trunk()+ ~ (default@- ~ ::trunk())+', "-T", "commit_id")
		if (unused) {
			await jj(main.root, "new", "trunk()")
			notes.push("Moved default@ to a new commit on trunk().")
		}
	}
	await unlink(ctx, session.id, pr.url)
	await ctx.session.synthetic({
		sessionID: session.id,
		description: `${pr.url}: merged`,
		text: [
			...notes,
			"",
			"Judge whether anything is left to do now that it's merged (cleanup, next steps of the task, work stacked on it), following your instructions. If nothing is, just say so.",
		].join("\n"),
	})
}

async function poll(ctx: any, checked: Map<string, string>) {
	const all = await sessions(ctx)
	// url -> session. A fork copies its parent's metadata: the PR stays with the parent.
	const linked = new Map<string, any>()
	for (const session of all) if (!session.fork) for (const url of Object.keys(prsOf(session))) linked.set(url, session)
	const urls = [...linked.keys()]

	const data = await graphql(`
		query {
			viewer { pullRequests(states: OPEN, first: 30, orderBy: { field: CREATED_AT, direction: DESC }) { nodes { ...pr } } }
			${urls.map((url, i) => `pr${i}: resource(url: ${JSON.stringify(url)}) { ...pr }`).join("\n")}
		}
		fragment pr on PullRequest {
			url state createdAt headRefName headRefOid baseRefName mergeable headRepository { nameWithOwner }
			commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
		}
	`)

	// my PRs opened in the last day nobody linked, looked at once per head commit.
	const fresh = (data.viewer?.pullRequests.nodes ?? []).filter(
		(pr: any) =>
			pr && !linked.has(pr.url) && checked.get(pr.url) !== pr.headRefOid && Date.now() - Date.parse(pr.createdAt) < 24 * 60 * 60_000,
	)
	await autoLink(ctx, all, fresh).catch((error) => console.error("zoriya.github: auto-linking failed", error))
	for (const pr of fresh) checked.set(pr.url, pr.headRefOid)

	for (const [i, url] of urls.entries()) {
		// the url as linked, GitHub may spell it differently.
		const pr = data[`pr${i}`] && { ...data[`pr${i}`], url }
		const session = linked.get(url)
		try {
			if (pr?.state === "OPEN") await onOpen(ctx, session, pr)
			if (pr?.state === "MERGED") await onMerged(ctx, session, pr)
			if (pr?.state === "CLOSED") {
				await unlink(ctx, session.id, url)
				await note(ctx, session.id, `${url} was closed without being merged, it's no longer linked to this session.`)
			}
		} catch (error) {
			console.error(`zoriya.github: handling ${url} failed`, error)
		}
	}
}

export default {
	id: "zoriya.github",
	async setup(ctx: any) {
		await ctx.tool.transform((editor: any) => {
			editor.add({
				name: "link_pr",
				description:
					"Link a GitHub pull request to your session. Call it right after you create a pull request: you will then be woken up when its CI fails or it gets merge conflicts, and once it's merged (after your workspace is deleted if everything in it was in the PR).",
				input: {
					type: "object",
					properties: { url: { type: "string", description: "URL of the pull request, as printed by `gh pr create`" } },
					required: ["url"],
					additionalProperties: false,
				},
				options: { codemode: false },
				async execute({ url }: { url: string }, context: { sessionID: string }) {
					// subagents link to the session the human talks to.
					let session = await ctx.session.get({ sessionID: context.sessionID })
					while (session.parentID) session = await ctx.session.get({ sessionID: session.parentID })
					const { viewer, pr } = await graphql(
						`query { viewer { login } pr: resource(url: ${JSON.stringify(url)}) { ... on PullRequest { url state author { login } } } }`,
					)
					if (!pr?.url) throw new Error(`${url} isn't a pull request GitHub knows.`)
					// the agent gets told to force-push the PR's branch: never someone else's.
					if (pr.author?.login !== viewer.login) throw new Error(`${pr.url} was opened by ${pr.author?.login}, only your own pull requests can be linked.`)
					if (pr.state !== "OPEN") throw new Error(`${pr.url} is ${pr.state.toLowerCase()}, only open pull requests can be linked.`)
					// the url GitHub spells, the watcher compares it with the ones it gets.
					await link(ctx, session.id, pr.url)
					return { content: `Linked ${pr.url} to this session.` }
				},
			})
		})

		// plugins are instantiated per location: one watcher for the whole server, using any loaded location.
		const state = ((globalThis as any)[Symbol.for("zoriya.github")] ??= { instances: new Set(), checked: new Map() })
		state.instances.add(ctx)
		// the timer outlives a reload of this module, it runs the code loaded last.
		state.poll = () => poll(state.instances.values().next().value, state.checked)
		state.timer ??= setInterval(async () => {
			if (state.running) return
			state.running = true
			await state.poll().catch((error: unknown) => console.error("zoriya.github: poll failed", error))
			state.running = false
		}, 60_000)
		return () => {
			state.instances.delete(ctx)
			if (state.instances.size) return
			clearInterval(state.timer)
			state.timer = undefined
		}
	},
}
