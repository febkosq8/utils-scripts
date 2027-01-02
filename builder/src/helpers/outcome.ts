import type { Picks, Script } from "../interfaces/Options.ts";
import type { XrayConditions } from "../interfaces/Xray.ts";

// With this option, a script does not ask anything.
const DEFAULTS_FLAG = "--defaults";

/** What happens with the options of a command. asked means that it depends on an answer that the script asks for. */
export interface Outcome {
	state: "happens" | "asked" | "skipped";
	/** Why it is skipped, in words. */
	reason?: string;
}

/** Splits an entry such as --steps=docker. One without a = stands for every value of the option. */
export function splitEntry(entry: string): { flag: string; value?: string } {
	const [flag, ...valueParts] = entry.split("=");
	return valueParts.length > 0 ? { flag, value: valueParts.join("=") } : { flag };
}

/** An entry as it is in a command, such as --steps docker. */
export function showEntry(entry: string): string {
	const { flag, value } = splitEntry(entry);
	return value === undefined ? flag : `${flag} ${value}`;
}

function isInCommand(entry: string, picks: Picks): boolean {
	const { flag, value } = splitEntry(entry);
	return flag in picks && (value === undefined || picks[flag].includes(value));
}

/** Such as --node, --docker or --git. A long list has only its first option, as the details show all of them. */
function joinEntries(entries: string[]): string {
	const names = entries.map(showEntry);
	if (names.length > 3) return `${names[0]} or one of ${names.length - 1} other options`;
	return names.length > 1 ? `${names.slice(0, -1).join(", ")} or ${names.at(-1)}` : names[0];
}

/** Whether a step is there only for a script that asks questions. Each script that asks has the option to ask nothing. */
export function isForQuestions({ notWith }: XrayConditions): boolean {
	return notWith?.includes(DEFAULTS_FLAG) ?? false;
}

export function canAskQuestions({ options }: Script): boolean {
	return options.some(({ flag }) => flag === DEFAULTS_FLAG);
}

/** Whether the command tells the script to ask nothing. */
export function hasDefaults(picks: Picks): boolean {
	return DEFAULTS_FLAG in picks;
}

/** Whether something happens with the picked options. Without any condition on options, it does. */
export function getOutcome(conditions: XrayConditions, picks: Picks): Outcome {
	const { onlyWith = [], notWith = [], otherwise = "skipped", withDefaults = "skipped" } = conditions;

	const blocker = notWith.find((entry) => isInCommand(entry, picks));
	if (blocker) return { state: "skipped", reason: `Skipped, as you use ${showEntry(blocker)}.` };
	// A question that no option answers has no onlyWith.
	const isAlways = onlyWith.length === 0 && otherwise !== "asked";
	if (isAlways || onlyWith.some((entry) => isInCommand(entry, picks))) return { state: "happens" };

	// The option is there, but only with other values.
	const otherChoice = onlyWith.map(splitEntry).find(({ flag }) => flag in picks);
	if (otherChoice)
		return { state: "skipped", reason: `Skipped, as ${otherChoice.value} is not in your ${otherChoice.flag}.` };

	const isDefault = otherwise === "asked" && hasDefaults(picks);
	const state = isDefault ? withDefaults : otherwise;
	if (state !== "skipped") return { state };
	const cause = isDefault ? `Skipped, as you use ${DEFAULTS_FLAG}` : "Skipped";
	const remedy = onlyWith.length > 0 ? ` It happens with ${joinEntries(onlyWith)}.` : "";
	return { state, reason: `${cause}.${remedy}` };
}
