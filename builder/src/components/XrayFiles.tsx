import SearchField from "@builder/components/SearchField";
import XrayRow, { XrayRows } from "@builder/components/XrayRow";
import { ActionTag, ConditionTags, fileTags } from "@builder/components/XrayTags";
import { getFileTags, hasAction, type FileTag, type JoinedFile } from "@builder/helpers/xray";
import type { Script } from "@builder/interfaces/Options";
import type { XrayFile } from "@builder/interfaces/Xray";
import { Pill, Switch, Tag } from "@febkosq8/arc";
import { useState } from "react";

// With fewer files than this, a search box and filters are only in the way.
const FILES_FOR_FILTERS = 6;

/** The actions in the order of the filter. */
const allActions: XrayFile["action"][] = ["create", "modify", "delete", "move", "permissions"];

/** What was done to a path, in tags. */
export function FileTags({ tags, isTemporary }: { tags: FileTag[]; isTemporary: boolean }) {
	return (
		<>
			{tags.map((fileTag) => (
				<ActionTag key={fileTag} fileTag={fileTag} />
			))}
			{isTemporary && <Tag variant="outline">Temporary</Tag>}
		</>
	);
}

interface FileChangesProps {
	script: Script;
	joinedFile: JoinedFile;
	/** Goes to a step. With it, each change has a link to its step. */
	onStep?: (stepId: string) => void;
}

/** Everything that was done to one path and why. */
export function FileChanges({ script, joinedFile, onStep }: FileChangesProps) {
	const { isTemporary, changes } = joinedFile;
	const hasActions = new Set(changes.map(([{ file }]) => file.action)).size > 1;
	return (
		<ul className="flex max-w-4xl min-w-0 flex-col gap-3 text-sm wrap-break-word">
			{changes.map((entries, changeIndex) => {
				const { action, what, why, when, backup, temporary } = entries[0].file;
				return (
					<li key={changeIndex} className="flex flex-col gap-1">
						{entries.map(({ file, step }, entryIndex) => (
							<div key={entryIndex} className="flex flex-wrap items-center gap-x-1.5 gap-y-1 empty:hidden">
								{hasActions && <span className="font-bold">{fileTags[action].label}</span>}
								{onStep && (
									<button
										type="button"
										className="w-fit cursor-pointer rounded-sm py-1 text-left font-medium underline underline-offset-4 hover:text-primary focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none"
										onClick={() => onStep(step.id)}
									>
										{step.label}: {step.step.title}
									</button>
								)}
								{temporary && !isTemporary && <Tag variant="outline">Temporary</Tag>}
								<ConditionTags script={script} conditions={file} />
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
	);
}

interface XrayFilesProps {
	script: Script;
	joinedFiles: JoinedFile[];
	onStep: (stepId: string) => void;
}

/** All files of a run as rows, with filters. */
export default function XrayFiles({ script, joinedFiles, onStep }: XrayFilesProps) {
	const [search, setSearch] = useState("");
	const [action, setAction] = useState<XrayFile["action"] | null>(null);
	const [hideTemporary, setHideTemporary] = useState(false);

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

	if (joinedFiles.length === 0) return <p className="text-muted-foreground">It touches no files.</p>;
	return (
		<div className="flex min-w-0 flex-col gap-3">
			<div className="flex flex-wrap items-center gap-x-4 gap-y-2 empty:hidden">
				{joinedFiles.length >= FILES_FOR_FILTERS && (
					<>
						<SearchField label="Find a file" className="w-full sm:w-56" value={search} onChange={setSearch} />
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
									{choice ? fileTags[choice].label : "All"} ({getMatchingFiles(choice).length})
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
			</div>
			<p role="status" className={matchingFiles.length === 0 ? "text-muted-foreground" : "sr-only"}>
				{matchingFiles.length === 0 ? "No file matches." : `Files that match: ${matchingFiles.length}.`}
			</p>
			{matchingFiles.length > 0 && (
				<XrayRows>
					{matchingFiles.map((joinedFile) => (
						<XrayRow
							key={joinedFile.path}
							title={<code className="text-sm">{joinedFile.path}</code>}
							tags={<FileTags tags={getFileTags(joinedFile)} isTemporary={joinedFile.isTemporary} />}
						>
							<FileChanges script={script} joinedFile={joinedFile} onStep={onStep} />
						</XrayRow>
					))}
				</XrayRows>
			)}
		</div>
	);
}
