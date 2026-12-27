import type { Picks, Script, ScriptOption } from "../interfaces/Options.ts";

/** The value of a picked on/off option. */
export const SWITCHED_ON = "1";

const DEFAULTS_FLAG = "--defaults";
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

/** The flag and every flag it turns on, directly or through another one. */
function withImplied(script: Script, flag: string): Set<string> {
	const reached = new Set([flag]);
	for (const reachedFlag of reached) {
		const option = script.options.find((candidate) => candidate.flag === reachedFlag);
		for (const impliedFlag of option?.implies ?? []) reached.add(impliedFlag);
	}
	return reached;
}

function flagsConflict(script: Script, firstFlag: string, secondFlag: string): boolean {
	return script.options.some(
		(option) =>
			(option.flag === firstFlag && option.conflicts?.includes(secondFlag)) ||
			(option.flag === secondFlag && option.conflicts?.includes(firstFlag)),
	);
}

/** The flags that a picked option turns on, with the flag that does it. */
export function getImpliedFlags(script: Script, picks: Picks): Map<string, string> {
	const impliedFlags = new Map<string, string>();
	for (const pickedFlag of Object.keys(picks)) {
		for (const reachedFlag of withImplied(script, pickedFlag)) {
			if (reachedFlag !== pickedFlag) impliedFlags.set(reachedFlag, pickedFlag);
		}
	}
	return impliedFlags;
}

/** Sets an option, or removes it when it has no value left. Picking one drops every pick it cannot go with. */
export function setPick(script: Script, picks: Picks, flag: string, values: string[]): Picks {
	const { [flag]: _previousValues, ...otherPicks } = picks;
	if (filledValues(values).length === 0) return otherPicks;

	const newFlags = [...withImplied(script, flag)];
	const keptPicks = Object.entries(otherPicks).filter(([otherFlag]) => {
		const otherFlags = [...withImplied(script, otherFlag)];
		return !newFlags.some((newFlag) => otherFlags.some((other) => flagsConflict(script, newFlag, other)));
	});
	return { ...Object.fromEntries(keptPicks), [flag]: values };
}

function checkValue(option: ScriptOption, value: string): string | null {
	if (CONTROL_CHARACTER.test(value)) return "This has a character that cannot be used here.";
	if (option.type === "number") {
		if (!WHOLE_NUMBER.test(value)) return "Enter a whole number.";
		if (option.min !== undefined && Number(value) < option.min) return `The lowest value is ${option.min}.`;
		if (option.max !== undefined && Number(value) > option.max) return `The highest value is ${option.max}.`;
	}
	if (option.pattern && !new RegExp(option.pattern).test(value)) {
		return option.example ? `This does not look right. Example: ${option.example}` : "This does not look right.";
	}
	return null;
}

/** The problems to solve before the command can be copied, by flag. */
export function getErrors(script: Script, picks: Picks): Map<string, string> {
	const errors = new Map<string, string>();
	const impliedFlags = getImpliedFlags(script, picks);
	const isSet = (flag: string) => flag in picks || impliedFlags.has(flag);

	for (const option of script.options) {
		if (!(option.flag in picks)) {
			if (option.required && DEFAULTS_FLAG in picks) {
				errors.set(option.flag, `Required, because ${DEFAULTS_FLAG} asks no questions.`);
			}
			continue;
		}
		const valueError = filledValues(picks[option.flag])
			.map((value) => (option.type === "boolean" ? null : checkValue(option, value)))
			.find((error) => error !== null);
		const missingFlags = (option.requires ?? []).filter((flag) => !isSet(flag));

		if (valueError) errors.set(option.flag, valueError);
		else if (missingFlags.length > 0) errors.set(option.flag, `Also needs ${missingFlags.join(" and ")}.`);
	}
	return errors;
}

/** The command for the picked options, in the order of options.json. */
export function buildCommand(script: Script, picks: Picks): string {
	const commandParts = script.options.flatMap((option) => {
		if (!(option.flag in picks)) return [];
		if (option.type === "boolean") return [option.flag];
		const quote = option.valueName?.startsWith("<pathTo") ? quotePath : quoteValue;
		return filledValues(picks[option.flag]).map((value) => `${option.flag} ${quote(value)}`);
	});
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
	return searchParams.toString();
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
