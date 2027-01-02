import type { Picks, Script, ScriptFolder } from "../interfaces/Options.ts";
import type { ScriptXray, SharedXray, XrayConditions, XrayFile, XrayStep, XraySystem } from "../interfaces/Xray.ts";
import { getOutcome, type Outcome } from "./outcome.ts";
import { FILES_ADDRESS, LOAD_TIMEOUT_MS } from "./scripts.ts";

const SCHEMA_VERSION = 1;
const REPOSITORY_ROOT = "../../../";
// The steps of the code in scripts/setup/shared, for every script that loads it.
const SHARED_PATH = "scripts/setup/xray/shared.json";
// The _ keeps it apart from the options in a link, as no flag has one.
const VIEW_KEY = "_view";
const XRAY_VIEW = "xray";

// Each file is a part of the build of its own, so it is only loaded when GitHub gives no usable one.
const builtFiles = import.meta.glob<unknown>("../../../scripts/**/xray/*.json", { import: "default" });

export interface LoadedXray {
	xray: ScriptXray;
	/** The steps around those of the script. Only for a script that has them. */
	shared?: SharedXray;
	/** Whether GitHub gave no usable files, so these are the ones from the build. */
	isFallback: boolean;
}

/** A step with what the page needs to show it and to link to it. */
export interface NumberedStep {
	/** The id of its element on the page. */
	id: string;
	/** Its place in the X-ray, also when some steps are not shown. */
	number: number;
	/** What a link to it says, such as Step 1. */
	label: string;
	step: XrayStep;
	outcome: Outcome;
}

/** What the page shows things for. */
export interface XrayChoice {
	/** Null for all systems. */
	system: XraySystem | null;
	/** The options of the command. Null shows what happens with any options. */
	picks: Picks | null;
}

/** A part of a step. isAsked says that the script asks before it happens. */
export type ShownPart<Part extends XrayConditions> = Part & { isAsked: boolean };

/** A file together with the step that touches it. */
export interface StepFile {
	file: ShownPart<XrayFile>;
	step: NumberedStep;
}

/** A path with everything that is done to it. */
export interface JoinedFile {
	path: string;
	/** Whether it is there only during the run, whatever is done to it. */
	isTemporary: boolean;
	/** What is done to it. Entries that say the same are together, each with its own step, systems and options. */
	changes: StepFile[][];
}

/** What a tag says about a file. createOrModify is for a file that is made when it is missing, and else changed. */
export type FileTag = XrayFile["action"] | "createOrModify";

/** What a step deletes. Lasting is anything that was not only there during the run. */
export type Deletes = "nothing" | "temporary" | "lasting";

function getXrayPath(folder: ScriptFolder, script: Script): string {
	return `${folder.folder}/xray/${script.id}.json`;
}

export function hasXray(folder: ScriptFolder, script: Script): boolean {
	return REPOSITORY_ROOT + getXrayPath(folder, script) in builtFiles;
}

async function fetchFile(path: string): Promise<unknown> {
	const response = await fetch(FILES_ADDRESS + path, { signal: AbortSignal.timeout(LOAD_TIMEOUT_MS) });
	if (!response.ok) throw new Error(`${path}: GitHub answered with ${response.status}`);
	return response.json();
}

/** Reads the X-ray of a script, and the shared one when it needs that. It throws when a file is of no use to this site. */
async function readXray(
	folder: ScriptFolder,
	script: Script,
	readFile: (path: string) => Promise<unknown>,
): Promise<Omit<LoadedXray, "isFallback">> {
	const xray = (await readFile(getXrayPath(folder, script))) as ScriptXray;
	const isUsable =
		xray.schemaVersion === SCHEMA_VERSION &&
		xray.script === script.id &&
		xray.runs.length > 0 &&
		xray.runs.every((run) => Array.isArray(run.steps));
	if (!isUsable) throw new Error(`This site cannot use the X-ray of ${script.id}`);
	if (!xray.shared) return { xray };

	const shared = (await readFile(SHARED_PATH)) as SharedXray;
	if (shared.schemaVersion !== SCHEMA_VERSION || !Array.isArray(shared.before) || !Array.isArray(shared.after))
		throw new Error("This site cannot use the shared X-ray");
	return { xray, shared };
}

const loadedXrays = new Map<string, Promise<LoadedXray | null>>();

/** The X-ray of a script. It is read once, when it is first asked for. */
export function getXray(folder: ScriptFolder, script: Script): Promise<LoadedXray | null> {
	const path = getXrayPath(folder, script);
	const loading = loadedXrays.get(path) ?? loadXray(folder, script);
	loadedXrays.set(path, loading);
	return loading;
}

/** Reads the files from GitHub. If one of them fails, all come from the build. Gives null when that fails too. */
async function loadXray(folder: ScriptFolder, script: Script): Promise<LoadedXray | null> {
	const readBuiltFile = (path: string) => builtFiles[REPOSITORY_ROOT + path]();
	try {
		// While working on the site, the files on this computer are the ones to see.
		const readFile = import.meta.env.DEV ? readBuiltFile : fetchFile;
		return { ...(await readXray(folder, script, readFile)), isFallback: false };
	} catch (error) {
		console.warn("The X-ray from GitHub is not used.", error);
	}
	try {
		return { ...(await readXray(folder, script, readBuiltFile)), isFallback: true };
	} catch (error) {
		console.error("The X-ray could not be loaded.", error);
		return null;
	}
}

export function isXraySearch(search: string): boolean {
	return new URLSearchParams(search).get(VIEW_KEY) === XRAY_VIEW;
}

/** Adds the X-ray view to the part of a link after the ?. */
export function addXrayView(search: string): string {
	const searchParams = new URLSearchParams(search);
	searchParams.set(VIEW_KEY, XRAY_VIEW);
	return searchParams.toString();
}

/** Whether something is for the chosen system. Without a choice, everything is. */
export function isForSystem({ systems }: XrayConditions, system: XraySystem | null): boolean {
	return system === null || !systems || systems.includes(system);
}

/** Whether any of these steps, or a part of one, is only for some systems. */
export function hasSystems(steps: XrayStep[]): boolean {
	return steps.some((step) =>
		[step, ...(step.files ?? []), ...(step.effects ?? []), ...(step.manual ?? [])].some((part) => part.systems),
	);
}

/** The system that the command names, when it does. */
export function getCommandSystem({ systemOption }: ScriptXray, picks: Picks): XraySystem | null {
	const value = systemOption && picks[systemOption.flag]?.[0];
	if (!value) return null;
	return Object.entries(systemOption.values).find(([start]) => value.startsWith(start))?.[1] ?? null;
}

export function getStepFiles(steps: NumberedStep[], choice: XrayChoice): StepFile[] {
	return steps.flatMap((numberedStep) => {
		const { step, outcome } = numberedStep;
		return getShownParts(step, step.files, choice).map((file) => ({
			file: {
				...file,
				// Away from its step, a file must still say that it is only for some systems or options.
				systems: file.systems ?? step.systems,
				...(!file.onlyWith && { onlyWith: step.onlyWith, otherwise: step.otherwise }),
				notWith: file.notWith ?? step.notWith,
				isAsked: file.isAsked || outcome.state === "asked",
			},
			step: numberedStep,
		}));
	});
}

function groupBy<Item>(items: Item[], getKey: (item: Item) => string): Item[][] {
	const groups = new Map<string, Item[]>();
	for (const item of items) {
		const group = groups.get(getKey(item));
		if (group) group.push(item);
		else groups.set(getKey(item), [item]);
	}
	return [...groups.values()];
}

/** A folder is the same with and without a / at the end. */
function getPathKey({ path }: { path: string }): string {
	return path.replace(/[\\/]$/, "");
}

/** Puts all entries of one path together. */
export function joinFiles(stepFiles: StepFile[]): JoinedFile[] {
	return groupBy(stepFiles, ({ file }) => getPathKey(file)).map((entries) => ({
		path: entries[0].file.path,
		isTemporary: entries.every(({ file }) => file.temporary),
		changes: groupBy(entries, ({ file: { action, temporary, what, why, when, backup } }) =>
			JSON.stringify([action, temporary, what, why, when, backup]),
		),
	}));
}

/** The tags of a file. Created and Changed are never both there: a file that the run always makes is only created. */
export function getFileTags({ changes }: JoinedFile): FileTag[] {
	const files = changes.map(([{ file }]) => file);
	const actions = new Set<FileTag>(files.map(({ action }) => action));
	if (actions.has("create") && actions.has("modify")) {
		// The when of an entry that creates a file says that the file can be there already.
		const isAlwaysCreated = files.some(({ action, when }) => action === "create" && !when);
		actions.delete("modify");
		if (!isAlwaysCreated) {
			actions.delete("create");
			actions.add("createOrModify");
		}
	}
	const tagOrder: FileTag[] = ["create", "createOrModify", "modify", "delete", "move", "permissions"];
	return tagOrder.filter((fileTag) => actions.has(fileTag));
}

/**
 * The tags of a file inside one step. Created, Changed or Created or changed is the same as in the list of all files of the run.
 * The other tags are only there in the step that does it, so a step that makes a file does not say Deleted.
 */
export function getStepFileTags(stepFile: JoinedFile, runFiles: JoinedFile[]): FileTag[] {
	const isWritten = (fileTag: FileTag) => ["create", "createOrModify", "modify"].includes(fileTag);
	const stepTags = getFileTags(stepFile);
	const runFile = runFiles.find((file) => getPathKey(file) === getPathKey(stepFile));
	if (!runFile || !stepTags.some(isWritten)) return stepTags;
	return [...getFileTags(runFile).filter(isWritten), ...stepTags.filter((fileTag) => !isWritten(fileTag))];
}

/** Whether the tags of a file say that this was done to it. */
export function hasAction(joinedFile: JoinedFile, action: XrayFile["action"]): boolean {
	const tags = getFileTags(joinedFile);
	return tags.includes(action) || ((action === "create" || action === "modify") && tags.includes("createOrModify"));
}

/** What a step deletes: files, or other things such as packages. */
export function getDeletes(step: XrayStep, choice: XrayChoice): Deletes {
	const deletedFiles = getShownParts(step, step.files, choice).filter(({ action }) => action === "delete");
	const removesOther = getShownParts(step, step.effects, choice).some(({ action }) =>
		/\b(removes|deletes)\b/i.test(action),
	);
	if (removesOther || deletedFiles.some(({ temporary }) => !temporary)) return "lasting";
	return deletedFiles.length > 0 ? "temporary" : "nothing";
}

/** Such as 1 file, or 2 files. */
export function countWords(count: number, name: string): string {
	return `${count} ${name}${count === 1 ? "" : "s"}`;
}

function isSameList(first: string[] = [], second: string[] = []): boolean {
	return first.length === second.length && first.every((value) => second.includes(value));
}

/** The files, effects or commands of a step for what is chosen, without systems and options that the step itself has. */
export function getShownParts<Part extends XrayConditions>(
	step: XrayStep,
	parts: Part[] = [],
	{ system, picks }: XrayChoice,
): ShownPart<Part>[] {
	return parts
		.filter((part) => isForSystem(part, system))
		.map((part) => ({ part, state: picks ? getOutcome(part, picks).state : "happens" }))
		.filter(({ state }) => state !== "skipped")
		.map(({ part, state }) => ({
			...part,
			isAsked: state === "asked",
			systems: isSameList(part.systems, step.systems) ? undefined : part.systems,
			flags: isSameList(part.flags, step.flags) ? undefined : part.flags,
			onlyWith: isSameList(part.onlyWith, step.onlyWith) ? undefined : part.onlyWith,
			notWith: isSameList(part.notWith, step.notWith) ? undefined : part.notWith,
		}));
}

/** How many files, other changes and commands of a step are for the chosen system, but not for the command. */
export function countSkippedParts(step: XrayStep, choice: XrayChoice): number {
	const parts: XrayConditions[] = [...(step.files ?? []), ...(step.effects ?? []), ...(step.manual ?? [])];
	const everything = { ...choice, picks: null };
	return getShownParts(step, parts, everything).length - getShownParts(step, parts, choice).length;
}

/** Opens a step, and the row that it is in when it has one, and goes there. */
export function showStep(stepId: string): void {
	const stepRow = document.getElementById(stepId);
	if (!stepRow) return;
	for (let row: Element | null | undefined = stepRow; row; row = row.parentElement?.closest("details"))
		row.setAttribute("open", "");
	stepRow.scrollIntoView({ behavior: "instant" });
	stepRow.querySelector("summary")?.focus({ preventScroll: true });
}
