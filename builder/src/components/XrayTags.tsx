import PopoverTag from "@builder/components/PopoverTag";
import type { Picks, Script } from "@builder/interfaces/Options";
import type { XrayConditions, XrayFile, XraySystem } from "@builder/interfaces/Xray";
import { Button, Tag, type TagProps } from "@febkosq8/arc";
import { useState } from "react";
import type { IconType } from "react-icons";
import { FiArrowRight, FiEdit2, FiLock, FiPlus, FiTrash2 } from "react-icons/fi";

// A step can have over 20 options, which would push its text away on a phone.
const FLAGS_AT_START = 6;

const labelStyle = "text-xs text-muted-foreground";

interface ActionLook {
	label: string;
	icon: IconType;
	variant: TagProps["variant"];
}

/** The actions in the order of the filter. */
export const fileActions: Record<XrayFile["action"], ActionLook> = {
	create: { label: "Created", icon: FiPlus, variant: "success" },
	modify: { label: "Changed", icon: FiEdit2, variant: "warning" },
	delete: { label: "Deleted", icon: FiTrash2, variant: "destructive" },
	move: { label: "Moved", icon: FiArrowRight, variant: "secondary" },
	permissions: { label: "Permissions", icon: FiLock, variant: "outline" },
};

export const systemNames: Record<XraySystem, string> = {
	apt: "Debian and Ubuntu",
	dnf: "Fedora and RHEL",
	pacman: "Arch",
};

/** What was done to a file, as an icon and a word. */
export function ActionTag({ action }: { action: XrayFile["action"] }) {
	const { label, icon: Icon, variant } = fileActions[action];
	return (
		<Tag variant={variant} className="flex w-fit shrink-0 items-center gap-1">
			<Icon aria-hidden="true" className="size-3" />
			{label}
		</Tag>
	);
}

interface ConditionTagsProps {
	script: Script;
	/** The picks that are in the command. */
	activePicks: Picks;
	conditions: XrayConditions;
	/** What the options do to it. */
	flagsLabel?: string;
}

/** Tags for the systems that something is for, and the options that turn it on or change it. A click tells more. */
export function ConditionTags({ script, activePicks, conditions, flagsLabel = "Changed by:" }: ConditionTagsProps) {
	const { systems = [], flags = [] } = conditions;
	const [showAll, setShowAll] = useState(false);
	const shownFlags = showAll ? flags : flags.slice(0, FLAGS_AT_START);
	return (
		<>
			{systems.length > 0 && <span className={labelStyle}>Only on:</span>}
			{systems.map((system) => (
				<PopoverTag key={system} variant="secondary" help={`Only on ${systemNames[system]}, which use ${system}.`}>
					{system}
				</PopoverTag>
			))}
			{flags.length > 0 && <span className={labelStyle}>{flagsLabel}</span>}
			{shownFlags.map((flag) => {
				const isPicked = flag in activePicks;
				const description = script.options.find((option) => option.flag === flag)?.description ?? "";
				const state = isPicked ? "You picked this option." : "You did not pick this option.";
				return (
					<PopoverTag key={flag} variant={isPicked ? "primary" : "outline"} help={`${state} ${description}`}>
						{flag}
					</PopoverTag>
				);
			})}
			{flags.length > FLAGS_AT_START && (
				<Button type="button" size="xs" variant="ghost" aria-expanded={showAll} onClick={() => setShowAll(!showAll)}>
					{showAll ? "Show fewer options" : `Show ${flags.length - FLAGS_AT_START} more options`}
				</Button>
			)}
		</>
	);
}
