/** The shape of an options.json file. Keep it the same as options.schema.json, except for what the build adds. */
export interface ScriptFolder {
	schemaVersion: number;
	folder: string;
	title: string;
	readme: string;
	scripts: Script[];
}

export interface Script {
	id: string;
	name: string;
	description: string;
	path: string;
	/** Added by the build, from the script itself. A script without a version has none. */
	version?: string;
	url: string;
	platforms: string[];
	runAs: "root" | "user";
	baseCommand: string;
	commandTemplate: string;
	notes?: string[];
	options: ScriptOption[];
}

export interface ScriptOption {
	flag: string;
	type: "boolean" | "string" | "number" | "choice";
	valueName?: string;
	description: string;
	group?: string;
	default?: string | number | boolean;
	required?: boolean;
	repeatable?: boolean;
	choices?: string[];
	pattern?: string;
	min?: number;
	max?: number;
	example?: string;
	requires?: string[];
	implies?: string[];
	conflicts?: string[];
	warning?: string;
}

/** The picked options by flag. An option that is not picked has no entry. */
export type Picks = Record<string, string[]>;
