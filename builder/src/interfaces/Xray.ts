/** The shape of an X-ray file of a script. Keep it the same as xray.schema.json. */
export interface ScriptXray {
	schemaVersion: number;
	script: string;
	scriptVersion?: string;
	/** Whether the script also does the steps of shared.json. */
	shared?: boolean;
	/** The option whose value tells the system. A value belongs to the system whose start it has. */
	systemOption?: { flag: string; values: Record<string, XraySystem> };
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
	/** Options that change how it is done, not if. */
	flags?: string[];
	systems?: XraySystem[];
	/** It happens with one of these options. An entry is --flag, or --flag=value for one choice. */
	onlyWith?: string[];
	/** It does not happen with one of these options. */
	notWith?: string[];
	/** What happens without any option of onlyWith. Left out, it is skipped. asked can be there without onlyWith too. */
	otherwise?: "skipped" | "happens" | "asked";
	/** When otherwise is asked: what happens with --defaults. Left out, it is skipped. */
	withDefaults?: "skipped" | "happens";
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
	/** Whether it can end or block a login or a remote connection. */
	canLockOut?: boolean;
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
