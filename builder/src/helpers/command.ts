import type { OptionGroup, Picks, Script, ScriptOption } from "../interfaces/Options.ts";

/** The value of a picked on/off option. */
export const SWITCHED_ON = "1";

// The _ keeps it apart from the options in a link, as no flag has one.
const INTERACTIVE_KEY = "_interactive";
const PLAIN_VALUE = /^[A-Za-z0-9_./:@%+=,-]+$/;
const WHOLE_NUMBER = /^(0|[1-9][0-9]*)$/;
// A pasted control character can end the paste early and run what follows it.
const CONTROL_CHARACTER = /\p{Cc}/u;

/** Quotes a value for POSIX sh. */
export function quoteValue(value: string): string {
	return PLAIN_VALUE.test(value) ? value : `'${value.replaceAll("'", "'\\''")}'`;
}

/** Quotes a path, but keeps a leading ~/ bare, so the shell still turns it into the home folder. */
function quotePath(path: string): string {
	if (!path.startsWith("~/")) return quoteValue(path);
	const rest = path.slice(2);
	return rest === "" ? "~/" : `~/${quoteValue(rest)}`;
}

function filledValues(values: string[] | undefined): string[] {
	return (values ?? []).filter((value) => value !== "");
}

function findOption(script: Script, flag: string): ScriptOption | undefined {
	return script.options.find((option) => option.flag === flag);
}

function flagsConflict(script: Script, firstFlag: string, secondFlag: string): boolean {
	return script.options.some(
		(option) =>
			(option.flag === firstFlag && option.conflicts?.includes(secondFlag)) ||
			(option.flag === secondFlag && option.conflicts?.includes(firstFlag)),
	);
}

/** Whether a flag is picked or on by default. */
function isSet(script: Script, picks: Picks, flag: string): boolean {
	if (flag in picks) return true;
	if (flag.replace("--", "--no-") in picks) return false;
	const option = findOption(script, flag);
	return option?.type === "boolean" && isOnByDefault(script, picks, option);
}

/** Whether an on/off option is on when it is not picked. Its default can depend on others, such as "on with --node". */
export function isOnByDefault(script: Script, picks: Picks, option: ScriptOption): boolean {
	if (option.default === undefined || option.default === false) return false;
	if (getBlockers(script, picks, option).length > 0) return false;
	if (typeof option.default !== "string") return option.default === true;
	const [condition = ""] = option.default.split(", or else");
	const neededFlags = condition.match(/--[a-z0-9-]+/g) ?? [];
	const isNeededSet = (flag: string) => isSet(script, picks, flag);
	return condition.includes(" and ") ? neededFlags.every(isNeededSet) : neededFlags.some(isNeededSet);
}

/** Something that keeps an option from being used. */
export interface Blocker {
	label: string;
	/** What to do about it. */
	help: string;
}

/** The tab that an option is in, as the end of a sentence. */
function inItsTab(option: ScriptOption | undefined): string {
	return option?.group ? ` in ${option.group}` : "";
}

function getMissingFlagHelp(script: Script, flag: string): string {
	const option = findOption(script, flag);
	const action = option?.type === "boolean" ? "Turn on" : "Fill in";
	return `${action} ${flag}${inItsTab(option)} to use this field.`;
}

/** Why an option is of no use now. Empty when it can be used. */
export function getBlockers(script: Script, picks: Picks, option: ScriptOption): Blocker[] {
	// A --no- option is of no use when the option that it turns off is not either.
	const mainOption = findOption(script, option.flag.replace("--no-", "--")) ?? option;
	const missingFlags = (mainOption.requires ?? []).filter((flag) => {
		// Of two options that need each other, the switch stays usable and opens the other one.
		const needEachOther = findOption(script, flag)?.requires?.includes(mainOption.flag);
		return !(needEachOther && mainOption.type === "boolean") && !isSet(script, picks, flag);
	});
	const missing = missingFlags.map((flag) => ({ label: `Needs ${flag}`, help: getMissingFlagHelp(script, flag) }));
	const disabledBy = script.options.flatMap((otherOption) =>
		(picks[otherOption.flag] ?? [])
			.filter((choice) => otherOption.disables?.[choice]?.includes(mainOption.flag))
			.map((choice) => ({
				label: `Needs ${choice}`,
				help: `Remove ${choice} from ${otherOption.flag}${inItsTab(otherOption)} to use this field.`,
			})),
	);
	return [...missing, ...disabledBy];
}

/** Whether the script cannot do without an option, given the other picks. */
export function isRequired(script: Script, picks: Picks, option: ScriptOption): boolean {
	if (option.required) return true;
	if (!option.requiredWithout || getBlockers(script, picks, option).length > 0) return false;
	return !option.requiredWithout.some((flag) => isSet(script, picks, flag));
}

/** The picks that are of use. The others keep their value on the page, but stay out of the command. */
export function getActivePicks(script: Script, picks: Picks): Picks {
	const usefulOptions = script.options.filter(
		(option) => option.flag in picks && getBlockers(script, picks, option).length === 0,
	);
	const activePicks = Object.fromEntries(usefulOptions.map(({ flag }) => [flag, picks[flag]]));
	// One that is left out can be what another one needs.
	const isDone = usefulOptions.length === Object.keys(picks).length;
	return isDone ? activePicks : getActivePicks(script, activePicks);
}

/** Sets an option, or removes it when it has no value left. Picking one drops every pick it cannot go with. */
export function setPick(script: Script, picks: Picks, flag: string, values: string[]): Picks {
	const { [flag]: _previousValues, ...otherPicks } = picks;
	if (filledValues(values).length === 0) return otherPicks;

	const keptPicks = Object.entries(otherPicks).filter(([otherFlag]) => !flagsConflict(script, flag, otherFlag));
	return { ...Object.fromEntries(keptPicks), [flag]: values };
}

function checkValue(option: ScriptOption, value: string): string | null {
	if (CONTROL_CHARACTER.test(value))
		return "It has a hidden character, such as a tab. Type it yourself instead of pasting it.";
	if (option.type === "number") {
		if (!WHOLE_NUMBER.test(value)) return "Use only digits, with no 0 in front.";
		if (option.min !== undefined && Number(value) < option.min) return `The lowest value is ${option.min}.`;
		if (option.max !== undefined && Number(value) > option.max) return `The highest value is ${option.max}.`;
	}
	const failedCheck = option.checks?.find(({ pattern }) => !new RegExp(pattern).test(value));
	if (!failedCheck) return null;
	return option.example ? `${failedCheck.error}\nExample: ${option.example}` : failedCheck.error;
}

/** The required options that are still empty. */
export function getEmptyRequiredFlags(script: Script, picks: Picks): string[] {
	const emptyOptions = script.options.filter((option) => !(option.flag in picks) && isRequired(script, picks, option));
	return emptyOptions.map((option) => option.flag);
}

/** The first group of options of which one is needed, while none is picked. */
export function getEmptyGroup(script: Script, picks: Picks): OptionGroup | undefined {
	return script.needsOneOf?.find(({ flags, when, unless = {} }) => {
		const isOff = when !== undefined && !isSet(script, picks, when);
		const isSkipped = Object.entries(unless).some(([flag, value]) => picks[flag]?.includes(value));
		return !isOff && !isSkipped && !flags.some((flag) => flag in picks);
	});
}

/** What is wrong with the picked choices of an option. */
function checkChoices(script: Script, picks: Picks, option: ScriptOption): string | null {
	const choices = picks[option.flag];
	if (option.mustInclude && !choices.includes(option.mustInclude))
		return `Pick ${option.mustInclude} too. It must be one of them.`;
	for (const choice of choices) {
		const missingFlag = option.choiceRequires?.[choice]?.find((flag) => !isSet(script, picks, flag));
		if (missingFlag) {
			const tab = inItsTab(findOption(script, missingFlag));
			return `${choice} needs ${missingFlag}. Turn that on${tab}, or take ${choice} out.`;
		}
	}
	return null;
}

/** What is wrong with the picked options, by flag. */
export function getErrors(script: Script, picks: Picks): Map<string, string> {
	const errors = new Map<string, string>();

	for (const option of script.options) {
		if (!(option.flag in picks)) continue;
		const valueError = filledValues(picks[option.flag])
			.map((value) => (option.type === "boolean" ? null : checkValue(option, value)))
			.find((error) => error !== null);
		const choiceError = checkChoices(script, picks, option);
		const missingFlags = (option.requires ?? []).filter((flag) => !isSet(script, picks, flag));

		if (valueError) errors.set(option.flag, valueError);
		else if (choiceError) errors.set(option.flag, choiceError);
		else if (missingFlags.length > 0) errors.set(option.flag, `Also needs ${missingFlags.join(" and ")}.`);
	}
	return errors;
}

/** The picked options as they are in the command, in the order of options.json. */
export function getCommandParts(script: Script, picks: Picks): string[] {
	return script.options.flatMap((option) => {
		if (!(option.flag in picks)) return [];
		if (option.type === "boolean") return [option.flag];
		const quote = option.valueName?.startsWith("<pathTo") ? quotePath : quoteValue;
		return filledValues(picks[option.flag]).map((value) => `${option.flag} ${quote(value)}`);
	});
}

/** The command for the picked options. */
export function buildCommand(script: Script, picks: Picks): string {
	const commandParts = getCommandParts(script, picks);
	if (commandParts.length === 0) return script.baseCommand;
	// A function, because a string would give $ in a value a special meaning.
	return script.commandTemplate.replace("{args}", () => commandParts.join(" "));
}

/** Puts the picks in a link, such as user=alex&skip=firewall&skip=fail2ban. */
export function picksToSearch(script: Script, picks: Picks): string {
	const searchParams = new URLSearchParams();
	for (const option of script.options) {
		for (const value of filledValues(picks[option.flag])) searchParams.append(option.flag.replace(/^-+/, ""), value);
	}
	// Without any pick, the link would open in interactive mode again.
	if (script.interactive && searchParams.size === 0) searchParams.set(INTERACTIVE_KEY, "off");
	return searchParams.toString();
}

/** Whether a link opens in interactive mode: the script has one, and the link has no picks and does not turn it off. */
export function isInteractiveSearch(script: Script, search: string): boolean {
	if (!script.interactive || new URLSearchParams(search).get(INTERACTIVE_KEY) === "off") return false;
	return Object.keys(picksFromSearch(script, search)).length === 0;
}

/** Reads the picks from a link. What the script does not know is left out. */
export function picksFromSearch(script: Script, search: string): Picks {
	const searchParams = new URLSearchParams(search);
	let picks: Picks = {};
	for (const option of script.options) {
		const values = searchParams.getAll(option.flag.replace(/^-+/, "")).filter((value) => {
			if (option.type === "boolean") return value === SWITCHED_ON;
			if (option.type === "choice") return option.choices?.includes(value);
			return !CONTROL_CHARACTER.test(value);
		});
		if (values.length > 0) picks = setPick(script, picks, option.flag, option.repeatable ? values : values.slice(0, 1));
	}
	return picks;
}
