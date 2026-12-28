import type { Script, ScriptFolder } from "../interfaces/Options.ts";

// Every options.json in the repository is built into the site, so a new one shows up by itself.
const optionsFiles = import.meta.glob<ScriptFolder>("../../../scripts/**/options.json", {
	eager: true,
	import: "default",
});

/** The folders in the order of their path depth, so the general ones come first. */
export const scriptFolders: ScriptFolder[] = Object.values(optionsFiles).sort(
	(first, second) =>
		first.folder.split("/").length - second.folder.split("/").length || first.folder.localeCompare(second.folder),
);

export const platforms: string[] = [
	...new Set(scriptFolders.flatMap((folder) => folder.scripts.flatMap((script) => script.platforms))),
];

/** The page of a script, such as /setup/proxmox/proxmox-container. */
export function getScriptPage(folder: ScriptFolder, script: Script): string {
	return `${folder.folder.replace(/^scripts/, "")}/${script.id}`;
}

export function findScript(page: string): { folder: ScriptFolder; script: Script } | null {
	for (const folder of scriptFolders) {
		const script = folder.scripts.find((candidate) => getScriptPage(folder, candidate) === page);
		if (script) return { folder, script };
	}
	return null;
}
