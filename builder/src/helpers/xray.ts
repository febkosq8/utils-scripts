import type { Script, ScriptFolder } from "../interfaces/Options.ts";
import type { ScriptXray, SharedXray, XrayConditions, XrayFile, XrayStep, XraySystem } from "../interfaces/Xray.ts";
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
	label: string;
	step: XrayStep;
}

/** A file together with the step that touches it. */
export interface StepFile {
	file: XrayFile;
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

export function getStepFiles(steps: NumberedStep[], system: XraySystem | null): StepFile[] {
	return steps.flatMap((numberedStep) =>
		getShownParts(numberedStep.step, numberedStep.step.files, system).map((file) => ({
			// Away from its step, a file must still say that it is only for some systems.
			file: { ...file, systems: file.systems ?? numberedStep.step.systems },
			step: numberedStep,
		})),
	);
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

/** Puts all entries of one path together. A folder is the same with and without a / at the end. */
export function joinFiles(stepFiles: StepFile[]): JoinedFile[] {
	return groupBy(stepFiles, ({ file }) => file.path.replace(/[\\/]$/, "")).map((entries) => ({
		path: entries[0].file.path,
		isTemporary: entries.every(({ file }) => file.temporary),
		changes: groupBy(entries, ({ file: { action, temporary, what, why, when, backup } }) =>
			JSON.stringify([action, temporary, what, why, when, backup]),
		),
	}));
}

function isSameList(first: string[] = [], second: string[] = []): boolean {
	return first.length === second.length && first.every((value) => second.includes(value));
}

/** The files, effects or commands of a step for the chosen system, without systems and options that the step itself has. */
export function getShownParts<Part extends XrayConditions>(
	step: XrayStep,
	parts: Part[] = [],
	system: XraySystem | null,
): Part[] {
	return parts
		.filter((part) => isForSystem(part, system))
		.map((part) => ({
			...part,
			systems: isSameList(part.systems, step.systems) ? undefined : part.systems,
			flags: isSameList(part.flags, step.flags) ? undefined : part.flags,
		}));
}

/** Opens the step when it is folded away, and goes there. */
export function showStep(stepId: string): void {
	const element = document.getElementById(stepId);
	if (!element) return;
	const fold = element.closest("details");
	if (fold) fold.open = true;
	element.scrollIntoView({ behavior: "instant" });
	element.focus({ preventScroll: true });
}
