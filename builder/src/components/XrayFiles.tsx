import SearchField from "@builder/components/SearchField";
import { ActionTag, ConditionTags, fileActions } from "@builder/components/XrayTags";
import { joinFiles, showStep, type JoinedFile, type StepFile } from "@builder/helpers/xray";
import type { Picks, Script } from "@builder/interfaces/Options";
import type { XrayFile } from "@builder/interfaces/Xray";
import { Button, Card, Pill, Switch, Tag } from "@febkosq8/arc";
import { useState } from "react";

// With fewer files than this, a search box and filters are only in the way.
const FILES_FOR_FILTERS = 6;
// The steps are below the list, so a long one starts short.
const FILES_AT_START = 10;

const allActions = Object.keys(fileActions) as XrayFile["action"][];

function hasAction({ changes }: JoinedFile, action: XrayFile["action"]): boolean {
	return changes.some(([{ file }]) => file.action === action);
}

interface FileDetailsProps {
	script: Script;
	activePicks: Picks;
	joinedFile: JoinedFile;
	/** Whether each change has a link to its step. */
	hasStepLinks?: boolean;
}

/** One path: everything that was done to it and why. */
export function FileDetails({ script, activePicks, joinedFile, hasStepLinks = false }: FileDetailsProps) {
	const { path, isTemporary, changes } = joinedFile;
	const actions = allActions.filter((action) => hasAction(joinedFile, action));
	return (
		<div className="grid gap-x-6 gap-y-1 text-sm lg:grid-cols-2">
			<div className="flex min-w-0 flex-col gap-1">
				<div className="flex flex-wrap items-center gap-1.5">
					{actions.map((action) => (
						<ActionTag key={action} action={action} />
					))}
					{isTemporary && <Tag variant="outline">Temporary</Tag>}
				</div>
				<code className="font-bold wrap-anywhere">{path}</code>
			</div>
			<ul className="flex min-w-0 flex-col gap-3 wrap-break-word">
				{changes.map((entries, changeIndex) => {
					const { action, what, why, when, backup, temporary } = entries[0].file;
					return (
						<li key={changeIndex} className="flex flex-col gap-1">
							{entries.map(({ file, step }, entryIndex) => (
								<div key={entryIndex} className="flex flex-wrap items-center gap-x-1.5 gap-y-1 empty:hidden">
									{actions.length > 1 && <span className="font-bold">{fileActions[action].label}</span>}
									{hasStepLinks && (
										<button
											type="button"
											className="w-fit cursor-pointer rounded-sm py-1 text-left font-medium underline underline-offset-4 hover:text-primary focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none"
											onClick={() => showStep(step.id)}
										>
											{step.label}: {step.step.title}
										</button>
									)}
									{temporary && !isTemporary && <Tag variant="outline">Temporary</Tag>}
									<ConditionTags script={script} activePicks={activePicks} conditions={file} />
								</div>
							))}
							<p>{what}</p>
							{why && <p className="text-muted-foreground">Why: {why}</p>}
							{when && <p className="text-muted-foreground">{when}</p>}
							{backup && (
								<p className="text-muted-foreground">
									{action === "move" ? "New name" : "Copy saved first"}: <code className="wrap-anywhere">{backup}</code>
								</p>
							)}
						</li>
					);
				})}
			</ul>
		</div>
	);
}

interface XrayFilesProps {
	script: Script;
	activePicks: Picks;
	stepFiles: StepFile[];
}

/** All files of a run, with filters. */
export default function XrayFiles({ script, activePicks, stepFiles }: XrayFilesProps) {
	const [search, setSearch] = useState("");
	const [action, setAction] = useState<XrayFile["action"] | null>(null);
	const [hideTemporary, setHideTemporary] = useState(false);
	const [showAll, setShowAll] = useState(false);

	const joinedFiles = joinFiles(stepFiles);
	const searchWords = search.trim().toLowerCase().split(/\s+/);
	const foundFiles = joinedFiles.filter(({ isTemporary, changes }) => {
		const fileText = changes
			.flat()
			.flatMap(({ file, step }) => [file.path, file.backup, file.what, file.why, step.step.title])
			.join(" ")
			.toLowerCase();
		return !(hideTemporary && isTemporary) && searchWords.every((word) => fileText.includes(word));
	});
	const usedActions = allActions.filter((candidate) => joinedFiles.some((file) => hasAction(file, candidate)));
	// Such as after another system was chosen.
	const activeAction = action && usedActions.includes(action) ? action : null;
	const getMatchingFiles = (candidate: XrayFile["action"] | null) =>
		foundFiles.filter((file) => candidate === null || hasAction(file, candidate));
	const matchingFiles = getMatchingFiles(activeAction);
	const shownFiles = showAll ? matchingFiles : matchingFiles.slice(0, FILES_AT_START);

	return (
		<Card hoverable={false} role="region" aria-label="Files" className="flex min-w-0 flex-col gap-3">
			<h2 className="text-xl font-bold">Files it touches</h2>
			{stepFiles.length === 0 && <p className="text-muted-foreground">It touches no files.</p>}
			{joinedFiles.length >= FILES_FOR_FILTERS && (
				<>
					<SearchField label="Find a file" className="w-full sm:max-w-xs" value={search} onChange={setSearch} />
					<div role="group" aria-label="What was done" className="flex flex-wrap gap-2">
						{[null, ...usedActions].map((choice) => (
							<Pill
								key={choice ?? "all"}
								size="sm"
								variant="outline"
								className="w-fit!"
								active={activeAction === choice}
								aria-pressed={activeAction === choice}
								onClick={() => setAction(choice)}
							>
								{choice ? fileActions[choice].label : "All"} ({getMatchingFiles(choice).length})
							</Pill>
						))}
					</div>
				</>
			)}
			{joinedFiles.some(({ isTemporary }) => isTemporary) && (
				<label className="flex w-fit items-center gap-2 text-sm">
					{/* The switch of arc has only one size. */}
					<span className="flex shrink-0 [zoom:0.7]">
						<Switch checked={hideTemporary} onChange={setHideTemporary} />
					</span>
					Hide files that are there only during the run
				</label>
			)}
			<p
				role="status"
				className={stepFiles.length > 0 && matchingFiles.length === 0 ? "text-muted-foreground" : "sr-only"}
			>
				{matchingFiles.length === 0 ? "No file matches." : `Files that match: ${matchingFiles.length}.`}
			</p>
			{shownFiles.length > 0 && (
				<ul className="flex flex-col divide-y divide-border">
					{shownFiles.map((joinedFile) => (
						<li key={joinedFile.path} className="py-3 first:pt-0 last:pb-0">
							<FileDetails script={script} activePicks={activePicks} joinedFile={joinedFile} hasStepLinks />
						</li>
					))}
				</ul>
			)}
			{matchingFiles.length > FILES_AT_START && (
				<Button
					type="button"
					size="sm"
					variant="outline-primary"
					className="w-fit"
					aria-expanded={showAll}
					onClick={() => setShowAll(!showAll)}
				>
					{showAll ? "Show fewer files" : `Show all ${matchingFiles.length} files`}
				</Button>
			)}
		</Card>
	);
}
