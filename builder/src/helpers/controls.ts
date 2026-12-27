import type { ScriptOption } from "../interfaces/Options.ts";

/** One control on the page: a single option, or an on/off option together with its --no- twin. */
export interface OptionControl {
	option: ScriptOption;
	offOption?: ScriptOption;
}

export interface ControlGroup {
	name: string;
	controls: OptionControl[];
}

export interface ControlSection {
	/** Empty for the controls without a section. */
	name: string;
	controls: OptionControl[];
}

/** Splits the controls of a group into its sections, in the order of options.json. */
export function splitIntoSections(controls: OptionControl[]): ControlSection[] {
	const getSection = ({ option }: OptionControl) => option.section ?? "";
	const names = [...new Set(controls.map(getSection))];
	return names.map((name) => ({ name, controls: controls.filter((control) => getSection(control) === name) }));
}

/** Groups the options as options.json does, with the required ones first in each group. */
export function groupControls(options: ScriptOption[]): ControlGroup[] {
	const findOption = (flag: string) => options.find((option) => option.flag === flag && option.type === "boolean");
	const groups = new Map<string, OptionControl[]>();

	for (const option of options) {
		const isOffTwin = option.flag.startsWith("--no-") && findOption(option.flag.replace("--no-", "--"));
		if (isOffTwin) continue;
		const offOption = option.type === "boolean" ? findOption(option.flag.replace("--", "--no-")) : undefined;
		const groupName = option.group ?? "Options";
		groups.set(groupName, [...(groups.get(groupName) ?? []), { option, offOption }]);
	}

	return [...groups].map(([name, controls]) => ({
		name,
		controls: controls.toSorted(
			(first, second) => Number(second.option.required ?? false) - Number(first.option.required ?? false),
		),
	}));
}
