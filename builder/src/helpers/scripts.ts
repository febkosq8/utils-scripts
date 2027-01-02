import type { Script, ScriptFolder } from "../interfaces/Options.ts";

export const FILES_ADDRESS = "https://raw.githubusercontent.com/febkosq8/utils-scripts/main/";
export const LOAD_TIMEOUT_MS = 4000;

// Every options.json in the repository is built into the site, so a new one shows up by itself.
const builtFolders = import.meta.glob<ScriptFolder>("../../../scripts/**/options.json", {
	eager: true,
	import: "default",
});

export interface ScriptLibrary {
	/** In the order of their path depth, so the general ones come first. */
	folders: ScriptFolder[];
	/** Whether GitHub gave no usable files, so these are the ones from the build. */
	isFallback: boolean;
}

function sortFolders(folders: ScriptFolder[]): ScriptFolder[] {
	return folders.toSorted(
		(first, second) =>
			first.folder.split("/").length - second.folder.split("/").length || first.folder.localeCompare(second.folder),
	);
}

/** Whether a file from GitHub is the same folder in a form that this site knows, with only https links. */
function isUsable(folder: ScriptFolder, builtFolder: ScriptFolder): boolean {
	const links = [folder.readme, ...folder.scripts.map((script) => script.url)];
	return (
		folder.schemaVersion === builtFolder.schemaVersion &&
		folder.folder === builtFolder.folder &&
		links.every((link) => link.startsWith("https://"))
	);
}

async function fetchFolder(path: string, builtFolder: ScriptFolder, signal: AbortSignal): Promise<ScriptFolder> {
	const response = await fetch(FILES_ADDRESS + path, { signal });
	if (!response.ok) throw new Error(`${path}: GitHub answered with ${response.status}`);
	const folder: ScriptFolder = await response.json();
	if (!isUsable(folder, builtFolder)) throw new Error(`${path}: this site cannot use this file`);
	// Only the build knows the versions, as they are in the scripts.
	const scripts = folder.scripts.map((script) => ({
		...script,
		version: findScript([builtFolder], getScriptPage(folder, script))?.script.version,
	}));
	return { ...folder, scripts };
}

/** Reads every options.json from GitHub. If one of them fails, all come from the build, so old and new never mix. */
export async function loadScriptLibrary(): Promise<ScriptLibrary> {
	const builtLibrary = { folders: sortFolders(Object.values(builtFolders)), isFallback: false };
	// While working on the site, the files on this computer are the ones to see.
	if (import.meta.env.DEV) return builtLibrary;
	try {
		const signal = AbortSignal.timeout(LOAD_TIMEOUT_MS);
		const folders = await Promise.all(
			Object.entries(builtFolders).map(([file, builtFolder]) =>
				fetchFolder(file.replace(/^(\.\.\/)+/, ""), builtFolder, signal),
			),
		);
		return { folders: sortFolders(folders), isFallback: false };
	} catch (error) {
		console.warn("The option files from GitHub are not used.", error);
		return { ...builtLibrary, isFallback: true };
	}
}

export function getPlatforms(folders: ScriptFolder[]): string[] {
	return [...new Set(folders.flatMap((folder) => folder.scripts.flatMap((script) => script.platforms)))];
}

/** The page of a script, such as /setup/proxmox/proxmox-container. */
export function getScriptPage(folder: ScriptFolder, script: Script): string {
	return `${folder.folder.replace(/^scripts/, "")}/${script.id}`;
}

export function findScript(folders: ScriptFolder[], page: string): { folder: ScriptFolder; script: Script } | null {
	for (const folder of folders) {
		const script = folder.scripts.find((candidate) => getScriptPage(folder, candidate) === page);
		if (script) return { folder, script };
	}
	return null;
}
