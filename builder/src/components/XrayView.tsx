import CopyButton from "@builder/components/CopyButton";
import Fold from "@builder/components/Fold";
import Notice from "@builder/components/Notice";
import XrayFiles from "@builder/components/XrayFiles";
import XrayStepCard from "@builder/components/XrayStepCard";
import XrayStepList from "@builder/components/XrayStepList";
import { ConditionTags, systemNames } from "@builder/components/XrayTags";
import { getScriptPage } from "@builder/helpers/scripts";
import {
	addXrayView,
	getStepFiles,
	hasSystems,
	isForSystem,
	type LoadedXray,
	type NumberedStep,
} from "@builder/helpers/xray";
import type { Picks, Script, ScriptFolder } from "@builder/interfaces/Options";
import type { XrayStep, XraySystem } from "@builder/interfaces/Xray";
import { Button } from "@febkosq8/arc";
import { use, useState } from "react";
import { FiInfo, FiXCircle } from "react-icons/fi";

// With fewer steps than this, a list of them is only in the way.
const STEPS_FOR_LIST = 5;

// The group cuts off a ring around a button, so it goes inside.
const groupButtonStyle = "focus-visible:ring-foreground! focus-visible:ring-offset-0! focus-visible:ring-inset!";

interface XrayViewProps {
	folder: ScriptFolder;
	script: Script;
	activePicks: Picks;
	loading: Promise<LoadedXray | null>;
}

function numberSteps(steps: XrayStep[], idStart: string, labelStart: string): NumberedStep[] {
	return steps.map((step, index) => ({ id: `${idStart}-${index + 1}`, label: `${labelStart} ${index + 1}`, step }));
}

/** What a script does in each step, which files it touches, and how to do it by hand. */
export default function XrayView({ folder, script, activePicks, loading }: XrayViewProps) {
	const loadedXray = use(loading);
	const [runId, setRunId] = useState("");
	const [system, setSystem] = useState<XraySystem | null>(null);

	if (!loadedXray)
		return (
			<Notice variant="destructive" icon={FiXCircle} title="The X-ray could not be loaded">
				<p>Check your connection and load the page again.</p>
			</Notice>
		);

	const { xray, shared, isFallback } = loadedXray;
	const run = xray.runs.find((candidate) => candidate.id === runId) ?? xray.runs[0];
	const before = numberSteps(shared?.before ?? [], "before", "At the start");
	const own = numberSteps(run.steps, "step", "Step");
	const after = numberSteps(shared?.after ?? [], "after", "At the end");
	const allSteps = [...own, ...before, ...after];

	const canChooseSystem = run.systems !== undefined || hasSystems(allSteps.map(({ step }) => step));
	const activeSystem = canChooseSystem ? system : null;
	const isShown = ({ step }: NumberedStep) => isForSystem(run, activeSystem) && isForSystem(step, activeSystem);
	const shownSteps = own.filter(isShown);
	const hiddenCount = own.length - shownSteps.length;
	const link = `${window.location.href.split("#")[0]}#${getScriptPage(folder, script)}?${addXrayView("")}`;

	const showSteps = (steps: NumberedStep[]) => (
		<ol className="flex list-none flex-col gap-4">
			{steps.filter(isShown).map((numberedStep) => (
				<li key={numberedStep.id}>
					<XrayStepCard script={script} activePicks={activePicks} system={activeSystem} numberedStep={numberedStep} />
				</li>
			))}
		</ol>
	);

	const showSharedSteps = (title: string, steps: NumberedStep[]) =>
		steps.some(isShown) && <Fold title={`${title} (${steps.filter(isShown).length})`}>{showSteps(steps)}</Fold>;

	return (
		<div className="flex min-w-0 flex-col gap-4">
			{isFallback && (
				<Notice variant="info" icon={FiInfo} title="The newest X-ray could not be loaded">
					<p>GitHub gave no usable answer. You see the one from the last update of this site.</p>
				</Notice>
			)}
			<div className="flex flex-wrap items-center justify-between gap-2">
				<p className="text-muted-foreground">
					All that {xray.scriptVersion ? `version ${xray.scriptVersion} of this script` : "this script"} does, step by
					step.
				</p>
				<CopyButton text={link} label="Copy link to X-ray" variant="outline-primary" />
			</div>
			<div className="flex flex-wrap items-start gap-x-6 gap-y-4 empty:hidden">
				{xray.runs.length > 1 && (
					<Button.Group aria-label="What the script is run for" selectedVariant="primary">
						{xray.runs.map(({ id, title }) => (
							<Button
								key={id}
								type="button"
								variant="ghost"
								className={groupButtonStyle}
								aria-pressed={run.id === id}
								onClick={() => setRunId(id)}
							>
								{title}
							</Button>
						))}
					</Button.Group>
				)}
				{canChooseSystem && (
					<div className="flex flex-col gap-1">
						<Button.Group aria-label="System" selectedVariant="primary">
							{[null, ...(Object.keys(systemNames) as XraySystem[])].map((choice) => (
								<Button
									key={choice ?? "all"}
									type="button"
									variant="ghost"
									className={groupButtonStyle}
									aria-pressed={activeSystem === choice}
									onClick={() => setSystem(choice)}
								>
									{choice ?? "All"}
								</Button>
							))}
						</Button.Group>
						<p role="status" className="text-sm text-muted-foreground">
							{activeSystem ? `Only what happens on ${systemNames[activeSystem]}.` : "For all systems."}
						</p>
					</div>
				)}
			</div>
			{(run.flags || run.systems || run.when) && (
				<div className="flex flex-wrap items-center gap-1.5 text-sm">
					<ConditionTags script={script} activePicks={activePicks} conditions={run} flagsLabel="Needs:" />
					{run.when && <span>{run.when}</span>}
				</div>
			)}
			{shownSteps.length >= STEPS_FOR_LIST && <XrayStepList steps={shownSteps} />}
			{/* The keys give every run a list and steps of its own, with no filter or open part left from the one before. */}
			<XrayFiles
				key={run.id}
				script={script}
				activePicks={activePicks}
				stepFiles={getStepFiles(allSteps.filter(isShown), activeSystem)}
			/>
			<section key={`steps of ${run.id}`} aria-label="Steps" className="flex min-w-0 flex-col gap-4">
				<h2 className="text-xl font-bold">Steps</h2>
				{showSharedSteps("At the start of every setup script", before)}
				{showSteps(own)}
				{hiddenCount > 0 && (
					<p className="text-sm text-muted-foreground">
						Steps that are only for other systems and not shown: {hiddenCount}.
					</p>
				)}
				{showSharedSteps("At the end of every setup script", after)}
			</section>
		</div>
	);
}
