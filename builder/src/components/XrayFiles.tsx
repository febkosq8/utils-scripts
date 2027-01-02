import SearchField from "@builder/components/SearchField";
import { ActionTag, ConditionTags, fileActions } from "@builder/components/XrayTags";
import { showStep, type StepFile } from "@builder/helpers/xray";
import type { Picks, Script } from "@builder/interfaces/Options";
import type { XrayFile } from "@builder/interfaces/Xray";
import { Button, Card, Pill, Switch, Tag } from "@febkosq8/arc";
import type { ReactNode } from "react";
import { useState } from "react";

// With fewer files than this, a search box and filters are only in the way.
const FILES_FOR_FILTERS = 6;
// The steps are below the list, so a long one starts short.
const FILES_AT_START = 10;

interface FileDetailsProps {
	script: Script;
	activePicks: Picks;
	file: XrayFile;
	/** Shown below the path. */
	children?: ReactNode;
}

/** One file: what was done to it and why. */
export function FileDetails({ script, activePicks, file, children }: FileDetailsProps) {
	const isMove = file.action === "move" && file.backup !== undefined;
	return (
		<div className="grid gap-x-6 gap-y-1 text-sm lg:grid-cols-2">
			<div className="flex min-w-0 flex-col gap-1">
				<div className="flex flex-wrap items-center gap-1.5">
					<ActionTag action={file.action} />
					{file.temporary && <Tag variant="outline">Temporary</Tag>}
					<ConditionTags script={script} activePicks={activePicks} conditions={file} />
				</div>
				<code className="font-bold wrap-anywhere">{file.path}</code>
				{isMove && (
					<p>
						New name: <code className="font-bold wrap-anywhere">{file.backup}</code>
					</p>
				)}
				{children}
			</div>
			<div className="flex min-w-0 flex-col gap-1 wrap-break-word">
				<p>{file.what}</p>
				{file.why && <p className="text-muted-foreground">Why: {file.why}</p>}
				{file.when && <p className="text-muted-foreground">{file.when}</p>}
				{file.backup && !isMove && (
					<p className="text-muted-foreground">
						Copy saved first: <code className="wrap-anywhere">{file.backup}</code>
					</p>
				)}
			</div>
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

	const searchWords = search.trim().toLowerCase().split(/\s+/);
	const foundFiles = stepFiles.filter(({ file, step }) => {
		const fileText = [file.path, file.backup, file.what, file.why, step.step.title].join(" ").toLowerCase();
		return !(hideTemporary && file.temporary) && searchWords.every((word) => fileText.includes(word));
	});
	const usedActions = (Object.keys(fileActions) as XrayFile["action"][]).filter((candidate) =>
		stepFiles.some(({ file }) => file.action === candidate),
	);
	// Such as after another system was chosen.
	const activeAction = action && usedActions.includes(action) ? action : null;
	const countFiles = (candidate: XrayFile["action"] | null) =>
		foundFiles.filter(({ file }) => candidate === null || file.action === candidate).length;
	const matchingFiles = foundFiles.filter(({ file }) => activeAction === null || file.action === activeAction);
	const shownFiles = showAll ? matchingFiles : matchingFiles.slice(0, FILES_AT_START);

	return (
		<Card hoverable={false} role="region" aria-label="Files" className="flex min-w-0 flex-col gap-3">
			<h2 className="text-xl font-bold">Files it touches</h2>
			{stepFiles.length === 0 && <p className="text-muted-foreground">It touches no files.</p>}
			{stepFiles.length >= FILES_FOR_FILTERS && (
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
								{choice ? fileActions[choice].label : "All"} ({countFiles(choice)})
							</Pill>
						))}
					</div>
				</>
			)}
			{stepFiles.some(({ file }) => file.temporary) && (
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
					{shownFiles.map(({ file, step }, index) => (
						<li key={index} className="py-3 first:pt-0 last:pb-0">
							<FileDetails script={script} activePicks={activePicks} file={file}>
								<button
									type="button"
									className="w-fit cursor-pointer rounded-sm py-1 text-left font-medium underline underline-offset-4 hover:text-primary focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none"
									onClick={() => showStep(step.id)}
								>
									{step.label}: {step.step.title}
								</button>
							</FileDetails>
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
