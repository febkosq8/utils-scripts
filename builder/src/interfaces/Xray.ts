/** The shape of an X-ray file of a script. Keep it the same as xray.schema.json. */
export interface ScriptXray {
	schemaVersion: number;
	script: string;
	scriptVersion?: string;
	/** Whether the script also does the steps of shared.json. */
	shared?: boolean;
	runs: XrayRun[];
}

/** The shape of shared.json: the steps that every setup script has. */
export interface SharedXray {
	schemaVersion: number;
	/** The version of each shared file that was read, by file name. */
	sharedVersions: Record<string, string>;
	before: XrayStep[];
	after: XrayStep[];
}

export type XraySystem = "apt" | "dnf" | "pacman";

/** When something happens. Without any of these, it always does. */
export interface XrayConditions {
	when?: string;
	flags?: string[];
	systems?: XraySystem[];
}

export interface XrayRun extends XrayConditions {
	id: string;
	title: string;
	steps: XrayStep[];
}

export interface XrayStep extends XrayConditions {
	title: string;
	what: string;
	why?: string;
	files?: XrayFile[];
	effects?: XrayEffect[];
	manual?: XrayManual[];
}

export interface XrayFile extends XrayConditions {
	path: string;
	action: "create" | "modify" | "delete" | "move" | "permissions";
	what: string;
	why?: string;
	/** Whether the file is there only during the run. Every entry of such a file has it, also the one that deletes it. */
	temporary?: boolean;
	/** The path of the copy that the script saves first. For a move, the new name of the file. */
	backup?: string;
}

export interface XrayEffect extends XrayConditions {
	kind: "package" | "service" | "download" | "firewall" | "user" | "setting" | "other";
	name: string;
	action: string;
	why?: string;
}

/** Commands that do a step by hand. */
export interface XrayManual extends XrayConditions {
	note?: string;
	runAs: "root" | "user";
	shell?: "sh" | "powershell";
	code: string;
}
