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
	/** Whether the script asks questions when it runs without options. */
	interactive?: boolean;
	baseCommand: string;
	commandTemplate: string;
	notes?: string[];
	needsOneOf?: OptionGroup[];
	options: ScriptOption[];
}

/** Options of which the script needs at least one. */
export interface OptionGroup {
	flags: string[];
	when?: string;
	unless?: Record<string, string>;
	reason: string;
}

export interface ScriptOption {
	flag: string;
	type: "boolean" | "string" | "number" | "choice";
	valueName?: string;
	description: string;
	group?: string;
	section?: string;
	default?: string | number | boolean;
	required?: boolean;
	requiredWithout?: string[];
	repeatable?: boolean;
	choices?: string[];
	checks?: { pattern: string; error: string }[];
	min?: number;
	max?: number;
	example?: string;
	requires?: string[];
	disables?: Record<string, string[]>;
	choiceRequires?: Record<string, string[]>;
	mustInclude?: string;
	conflicts?: string[];
	warning?: string;
}

/** The picked options by flag. An option that is not picked has no entry. */
export type Picks = Record<string, string[]>;
