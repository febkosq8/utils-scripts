import CopyButton from "@builder/components/CopyButton";
import Fold from "@builder/components/Fold";
import { FileChanges, FileTags } from "@builder/components/XrayFiles";
import XrayRow from "@builder/components/XrayRow";
import { AskedTag, ConditionTags, DeletesTag, LockOutTag } from "@builder/components/XrayTags";
import {
	countSkippedParts,
	countWords,
	getDeletes,
	getShownParts,
	getStepFileTags,
	joinFiles,
	type JoinedFile,
	type NumberedStep,
	type XrayChoice,
} from "@builder/helpers/xray";
import type { Script } from "@builder/interfaces/Options";
import type { XrayEffect, XrayManual } from "@builder/interfaces/Xray";
import { Tag } from "@febkosq8/arc";

const effectNames: Record<XrayEffect["kind"], string> = {
	package: "Package",
	service: "Service",
	download: "Download",
	firewall: "Firewall",
	user: "User",
	setting: "Setting",
	other: "Other",
};

// A value that the user must fill in, such as <userName>.
const PLACEHOLDER = /<[a-z][A-Za-z]*>/;

interface XrayStepRowProps {
	script: Script;
	choice: XrayChoice;
	numberedStep: NumberedStep;
	/** All files of the run, for tags that say the same as the list of files. */
	runFiles: JoinedFile[];
}

function ManualBlock({ script, manual }: { script: Script; manual: XrayManual }) {
	return (
		<div className="flex min-w-0 flex-col gap-2 text-sm">
			<div className="flex flex-wrap items-center gap-1.5">
				<Tag variant={manual.runAs === "root" ? "warning" : "secondary"}>
					{manual.runAs === "root" ? "Run as root" : "Run as your user"}
				</Tag>
				{manual.shell === "powershell" && <Tag variant="secondary">PowerShell</Tag>}
				<ConditionTags script={script} conditions={manual} />
			</div>
			{manual.note && <p>{manual.note}</p>}
			{manual.when && <p className="text-muted-foreground">{manual.when}</p>}
			{PLACEHOLDER.test(manual.code) && <p>Replace each part in &lt; &gt; with your own value first.</p>}
			<pre
				tabIndex={0}
				aria-label="Commands to do it by hand"
				className="max-h-96 overflow-auto rounded-md border border-border bg-background p-3 font-mono text-sm focus-visible:ring-2 focus-visible:ring-ring focus-visible:outline-none"
			>
				{manual.code}
			</pre>
			<div>
				<CopyButton text={manual.code} label="Copy commands" variant="outline-primary" />
			</div>
		</div>
	);
}

/** One step as a row. Open, it shows what the step does, what it touches and how to do it by hand. */
export default function XrayStepRow({ script, choice, numberedStep, runFiles }: XrayStepRowProps) {
	const { id, number, step, outcome } = numberedStep;
	const isSkipped = outcome.state === "skipped";
	// A skipped step shows all of what it would do.
	const shownChoice = isSkipped ? { ...choice, picks: null } : choice;
	const files = joinFiles(getShownParts(step, step.files, shownChoice).map((file) => ({ file, step: numberedStep })));
	const effects = getShownParts(step, step.effects, shownChoice);
	const manuals = getShownParts(step, step.manual, shownChoice);
	const skippedPartCount = countSkippedParts(step, shownChoice);
	const counts = [
		files.length > 0 && countWords(files.length, "file"),
		effects.length > 0 && countWords(effects.length, "other change"),
	].filter(Boolean);

	return (
		<XrayRow
			id={id}
			number={`${number}.`}
			title={<h2>{step.title}</h2>}
			isMuted={isSkipped}
			hint={outcome.reason ?? step.when}
			keepHint={isSkipped}
			tags={
				!isSkipped && (
					<>
						{outcome.state === "asked" && <AskedTag />}
						{!choice.system &&
							step.systems?.map((stepSystem) => (
								<Tag key={stepSystem} variant="outline">
									Only {stepSystem}
								</Tag>
							))}
						<DeletesTag deletes={getDeletes(step, choice)} />
						{step.canLockOut && <LockOutTag />}
					</>
				)
			}
			note={isSkipped ? undefined : counts.join(", ") || "Changes nothing"}
		>
			<div className="flex max-w-4xl flex-col gap-1 wrap-break-word">
				<p>{step.what}</p>
				{step.why && <p className="text-sm text-muted-foreground">Why: {step.why}</p>}
				{step.when && <p className="text-sm text-muted-foreground">{step.when}</p>}
				<div className="flex flex-wrap items-center gap-1.5 pt-1 empty:hidden">
					<ConditionTags script={script} conditions={step} />
				</div>
			</div>
			{files.length > 0 && (
				<div className="flex flex-col gap-2">
					<h3 className="text-sm font-bold">Files</h3>
					<ul className="flex flex-col gap-3 border-l-2 border-border pl-3">
						{files.map((joinedFile) => (
							<li key={joinedFile.path} className="flex min-w-0 flex-col gap-1 text-sm">
								<div className="flex flex-wrap items-center gap-x-2 gap-y-1">
									<code className="font-bold wrap-anywhere">{joinedFile.path}</code>
									<FileTags tags={getStepFileTags(joinedFile, runFiles)} isTemporary={joinedFile.isTemporary} />
								</div>
								<FileChanges script={script} joinedFile={joinedFile} />
							</li>
						))}
					</ul>
				</div>
			)}
			{effects.length > 0 && (
				<div className="flex flex-col gap-2">
					<h3 className="text-sm font-bold">Other changes</h3>
					<ul className="flex flex-col gap-3 border-l-2 border-border pl-3">
						{effects.map((effect, index) => (
							<li key={index} className="flex max-w-4xl min-w-0 flex-col gap-1 text-sm">
								<div className="flex flex-wrap items-center gap-x-2 gap-y-1">
									<span className="font-bold wrap-anywhere">{effect.name}</span>
									<Tag variant="secondary">{effectNames[effect.kind]}</Tag>
									<ConditionTags script={script} conditions={effect} />
								</div>
								<p>{effect.action}</p>
								{effect.why && <p className="text-muted-foreground">Why: {effect.why}</p>}
								{effect.when && <p className="text-muted-foreground">{effect.when}</p>}
							</li>
						))}
					</ul>
				</div>
			)}
			{manuals.length > 0 && (
				<Fold title="Do it by hand">
					{manuals.map((manual, index) => (
						<ManualBlock key={index} script={script} manual={manual} />
					))}
				</Fold>
			)}
			{skippedPartCount > 0 && (
				<p className="text-sm text-muted-foreground">
					Your command skips {countWords(skippedPartCount, "part")} of this step. To see all of it, choose Everything it
					can do at the top.
				</p>
			)}
		</XrayRow>
	);
}
