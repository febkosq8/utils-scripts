import PopoverTag from "@builder/components/PopoverTag";
import { showEntry, splitEntry } from "@builder/helpers/outcome";
import { countWords, type Deletes, type FileTag } from "@builder/helpers/xray";
import type { Script } from "@builder/interfaces/Options";
import type { XrayConditions, XraySystem } from "@builder/interfaces/Xray";
import { Button, Tag, type TagProps } from "@febkosq8/arc";
import { useState } from "react";
import type { IconType } from "react-icons";
import { FiAlertTriangle, FiArrowRight, FiEdit2, FiHelpCircle, FiLock, FiPlus, FiTrash2 } from "react-icons/fi";

// A step can have over 20 options, which would push its text away on a phone.
const OPTIONS_AT_START = 6;

const labelStyle = "text-xs text-muted-foreground";

interface TagLook {
	label: string;
	icon: IconType;
	variant: TagProps["variant"];
}

export const fileTags: Record<FileTag, TagLook> = {
	create: { label: "Created", icon: FiPlus, variant: "success" },
	createOrModify: { label: "Created or changed", icon: FiPlus, variant: "success" },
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

interface StepTagProps {
	/** For the summary: in how many steps it is so. */
	stepCount?: number;
}

function IconTag({ label, icon: Icon, variant, stepCount }: TagLook & StepTagProps) {
	return (
		<Tag variant={variant} className="flex w-fit shrink-0 items-center gap-1">
			<Icon aria-hidden="true" className="size-3" />
			{stepCount === undefined ? label : `${label} in ${countWords(stepCount, "step")}`}
		</Tag>
	);
}

/** What was done to a file, as an icon and a word. */
export function ActionTag({ fileTag }: { fileTag: FileTag }) {
	return <IconTag {...fileTags[fileTag]} />;
}

/** For a step that deletes something. Temporary files of the script itself stand out less. */
export function DeletesTag({ deletes, stepCount }: StepTagProps & { deletes: Deletes }) {
	if (deletes === "nothing") return null;
	return deletes === "lasting" ? (
		<IconTag label="Deletes" icon={FiTrash2} variant="destructive" stepCount={stepCount} />
	) : (
		<IconTag label="Deletes temporary files" icon={FiTrash2} variant="outline" />
	);
}

/** For a step that can cost someone their login, network access or sudo. */
export function LockOutTag({ stepCount }: StepTagProps) {
	return <IconTag label="Can lock you out" icon={FiAlertTriangle} variant="warning" stepCount={stepCount} />;
}

/** For what depends on an answer of the user. */
export function AskedTag({ stepCount }: StepTagProps) {
	return <IconTag label="The script asks first" icon={FiHelpCircle} variant="secondary" stepCount={stepCount} />;
}

interface OptionTagsProps {
	script: Script;
	label: string;
	/** Such as --docker or --steps=docker. */
	entries?: string[];
}

/** Options after a label. A click on one says what it does. */
function OptionTags({ script, label, entries = [] }: OptionTagsProps) {
	const [showAll, setShowAll] = useState(false);
	// A shared step can name an option that this script does not have.
	const options = entries.flatMap((entry) => {
		const option = script.options.find(({ flag }) => flag === splitEntry(entry).flag);
		return option ? [{ entry, description: option.description }] : [];
	});
	if (options.length === 0) return null;
	return (
		<div className="flex flex-wrap items-center gap-1.5">
			<span className={labelStyle}>{label}</span>
			{(showAll ? options : options.slice(0, OPTIONS_AT_START)).map(({ entry, description }) => (
				<PopoverTag key={entry} variant="outline" help={description}>
					{showEntry(entry)}
				</PopoverTag>
			))}
			{options.length > OPTIONS_AT_START && (
				<Button type="button" size="xs" variant="ghost" aria-expanded={showAll} onClick={() => setShowAll(!showAll)}>
					{showAll ? "Show fewer options" : `Show all ${options.length} options`}
				</Button>
			)}
		</div>
	);
}

const onlyWithLabels: Record<NonNullable<XrayConditions["otherwise"]>, string> = {
	skipped: "Only with:",
	asked: "When you say yes, or with:",
	happens: "By default, and with:",
};

interface ConditionTagsProps {
	script: Script;
	conditions: XrayConditions & { isAsked?: boolean };
}

/** For which systems and options something happens, and which options change it. */
export function ConditionTags({ script, conditions }: ConditionTagsProps) {
	const { systems = [], flags, onlyWith, notWith, otherwise = "skipped", isAsked } = conditions;
	return (
		<>
			{isAsked && <AskedTag />}
			{systems.length > 0 && <span className={labelStyle}>Only on:</span>}
			{systems.map((system) => (
				<PopoverTag key={system} variant="secondary" help={`Only on ${systemNames[system]}, which use ${system}.`}>
					{system}
				</PopoverTag>
			))}
			{otherwise === "asked" && !onlyWith && !isAsked && <span className={labelStyle}>When you say yes.</span>}
			<OptionTags script={script} label={onlyWithLabels[otherwise]} entries={onlyWith} />
			<OptionTags script={script} label="Not with:" entries={notWith} />
			<OptionTags script={script} label="Options that change this:" entries={flags} />
		</>
	);
}
