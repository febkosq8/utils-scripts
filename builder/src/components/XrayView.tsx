import CopyButton from "@builder/components/CopyButton";
import FlagText from "@builder/components/FlagText";
import Notice from "@builder/components/Notice";
import XrayFiles from "@builder/components/XrayFiles";
import XrayRow, { XrayRows } from "@builder/components/XrayRow";
import XrayStepRow from "@builder/components/XrayStepRow";
import XraySummary from "@builder/components/XraySummary";
import { ConditionTags, systemNames } from "@builder/components/XrayTags";
import { getCommandParts } from "@builder/helpers/command";
import { canAskQuestions, getOutcome, hasDefaults, isForQuestions } from "@builder/helpers/outcome";
import { getScriptPage } from "@builder/helpers/scripts";
import {
	addXrayView,
	countWords,
	getCommandSystem,
	getStepFiles,
	hasSystems,
	isForSystem,
	joinFiles,
	showStep,
	type LoadedXray,
	type NumberedStep,
	type XrayChoice,
} from "@builder/helpers/xray";
import type { Picks, Script, ScriptFolder } from "@builder/interfaces/Options";
import type { XrayRun, XrayStep, XraySystem } from "@builder/interfaces/Xray";
import { Button, Card, Tabs, TabsList, TabsPanel, TabsTab } from "@febkosq8/arc";
import { use, useRef, useState } from "react";
import { flushSync } from "react-dom";
import { FiAlertTriangle, FiEdit2, FiInfo, FiMaximize2, FiMinimize2, FiXCircle } from "react-icons/fi";

// The group cuts off a ring around a button, so it goes inside.
const groupButtonStyle = "focus-visible:ring-foreground! focus-visible:ring-offset-0! focus-visible:ring-inset!";

interface XrayViewProps {
	folder: ScriptFolder;
	script: Script;
	/** The options of the command on the Command tab. Empty when the script asks for everything. */
	picks: Picks;
	/** The part of a link after the ? that has these options. */
	search: string;
	loading: Promise<LoadedXray | null>;
	/** Goes to the Command tab. */
	onChangeCommand: () => void;
}

interface ChoiceButtonsProps<Choice> {
	label: string;
	choices: { value: Choice; name: string }[];
	active: Choice;
	onChoose: (value: Choice) => void;
}

/** Buttons next to each other, of which one is active. */
function ChoiceButtons<Choice extends string | boolean | null>({
	label,
	choices,
	active,
	onChoose,
}: ChoiceButtonsProps<Choice>) {
	return (
		<Button.Group aria-label={label} selectedVariant="primary">
			{choices.map(({ value, name }) => (
				<Button
					key={name}
					type="button"
					size="sm"
					variant="ghost"
					className={groupButtonStyle}
					aria-pressed={active === value}
					onClick={() => onChoose(value)}
				>
					{name}
				</Button>
			))}
		</Button.Group>
	);
}

function numberSteps(steps: XrayStep[] = [], idStart: string, labelStart: string, picks: Picks | null): NumberedStep[] {
	return steps.map((step, index) => ({
		id: `${idStart}-${index + 1}`,
		number: index + 1,
		label: `${labelStart} ${index + 1}`,
		step,
		outcome: picks ? getOutcome(step, picks) : { state: "happens" },
	}));
}

/** The run that the page opens with: the one that an option of the command asks for, or else the first that happens. */
function getDefaultRun(runs: XrayRun[], picks: Picks | null): XrayRun {
	if (!picks) return runs[0];
	const states = runs.map((run) => getOutcome(run, picks).state);
	const pickedRun = runs.find((run, index) => run.onlyWith && states[index] === "happens");
	return pickedRun ?? runs.find((_run, index) => states[index] !== "skipped") ?? runs[0];
}

/** What a script does in each step, which files it touches, and how to do it by hand. It follows the command of the user. */
export default function XrayView({
	folder,
	script,
	picks: commandPicks,
	search,
	loading,
	onChangeCommand,
}: XrayViewProps) {
	const loadedXray = use(loading);
	const [showsEverything, setShowsEverything] = useState(false);
	const [runId, setRunId] = useState("");
	// Undefined until the user chooses one, as the command can name the system too.
	const [chosenSystem, setChosenSystem] = useState<XraySystem | null>();
	const [list, setList] = useState("steps");
	const [showsSkipped, setShowsSkipped] = useState(false);
	const lists = useRef<HTMLDivElement>(null);

	if (!loadedXray)
		return (
			<Notice variant="destructive" icon={FiXCircle} title="The X-ray could not be loaded">
				<p>Check your connection and load the page again.</p>
			</Notice>
		);

	const { xray, shared, isFallback } = loadedXray;
	const picks = showsEverything ? null : commandPicks;
	const isRunSkipped = (run: XrayRun) => picks !== null && getOutcome(run, picks).state === "skipped";
	const shownRuns = xray.runs.filter((run) => !isRunSkipped(run));
	const skippedRuns = xray.runs.filter(isRunSkipped);
	const run = shownRuns.find(({ id }) => id === runId) ?? getDefaultRun(xray.runs, picks);
	const before = numberSteps(shared?.before, "before", "At the start", picks).filter(
		({ step }) => canAskQuestions(script) || !isForQuestions(step),
	);
	const own = numberSteps(run.steps, "step", "Step", picks);
	const after = numberSteps(shared?.after, "after", "At the end", picks);
	const allSteps = [...own, ...before, ...after];

	const canChooseSystem = run.systems !== undefined || hasSystems(allSteps.map(({ step }) => step));
	const wantedSystem = chosenSystem === undefined && picks ? getCommandSystem(xray, picks) : (chosenSystem ?? null);
	const system = canChooseSystem ? wantedSystem : null;
	const choice: XrayChoice = { system, picks };
	const isForChosenSystem = ({ step }: NumberedStep) => isForSystem(run, system) && isForSystem(step, system);
	const isSkipped = ({ outcome }: NumberedStep) => outcome.state === "skipped";
	const isShown = (step: NumberedStep) => isForChosenSystem(step) && (showsSkipped || !isSkipped(step));

	const stepsOfSystem = allSteps.filter(isForChosenSystem);
	const doneSteps = stepsOfSystem.filter((step) => !isSkipped(step));
	const skippedCount = stepsOfSystem.length - doneSteps.length;
	const doneCount = own.filter((step) => doneSteps.includes(step)).length;
	const otherSystemCount = own.filter((step) => !isForChosenSystem(step)).length;
	const joinedFiles = joinFiles(getStepFiles(doneSteps, choice));
	const everyFile = joinFiles(getStepFiles(stepsOfSystem, { system, picks: null }));
	const link = `${window.location.href.split("#")[0]}#${getScriptPage(folder, script)}?${addXrayView(search)}`;

	const commandParts = getCommandParts(script, commandPicks);
	// A script that asks when it has no options also asks for settings that no step depends on, such as a port. It does that
	// only in the run that it then does. Another run, such as the uninstall, asks only when one of its steps says so.
	const asksForSettings = script.interactive && getOutcome(run, {}).state !== "skipped";
	const hasQuestionStep = own.some(
		(step) => doneSteps.includes(step) && (step.outcome.state === "asked" || isForQuestions(step.step)),
	);
	const canAsk = shownRuns.length > 0 && !hasDefaults(commandPicks) && (asksForSettings || hasQuestionStep);

	/** Goes back to the start of the lists when the page is past it, as another list or closed rows can be much shorter. */
	const goToListStart = () => {
		if (lists.current && lists.current.getBoundingClientRect().top < 0)
			lists.current.scrollIntoView({ behavior: "instant" });
	};

	const changeList = (newList: string) => {
		flushSync(() => setList(newList));
		goToListStart();
	};

	const openRows = (isOpen: boolean) => {
		// Without :scope, the panel of the X-ray tab itself would count, and the rows of both lists would open.
		const rows = lists.current?.querySelectorAll<HTMLDetailsElement>(
			":scope [role=tabpanel]:not([hidden]) details[data-xray-row]",
		);
		for (const row of rows ?? []) row.open = isOpen;
		goToListStart();
	};

	const goToStep = (stepId: string) => {
		flushSync(() => setList("steps"));
		showStep(stepId);
	};

	const showSteps = (steps: NumberedStep[]) =>
		steps
			.filter(isShown)
			.map((numberedStep) => (
				<XrayStepRow
					key={numberedStep.id}
					script={script}
					choice={choice}
					numberedStep={numberedStep}
					runFiles={isSkipped(numberedStep) ? everyFile : joinedFiles}
				/>
			));

	const showSharedSteps = (title: string, steps: NumberedStep[]) =>
		steps.some(isShown) && (
			<XrayRow title={title} note={countWords(steps.filter(isShown).length, "step")}>
				<XrayRows>{showSteps(steps)}</XrayRows>
			</XrayRow>
		);

	return (
		<div className="flex min-w-0 flex-col gap-3">
			{isFallback && (
				<Notice variant="info" icon={FiInfo} title="The newest X-ray could not be loaded">
					<p>GitHub gave no usable answer. You see the one from the last update of this site.</p>
				</Notice>
			)}
			<Card hoverable={false} role="region" aria-label="What you see" className="flex min-w-0 flex-col gap-3 p-3!">
				<div className="flex flex-wrap items-center gap-x-4 gap-y-2">
					<ChoiceButtons
						label="What to show"
						choices={[
							{ value: false, name: "Your command" },
							{ value: true, name: "Everything it can do" },
						]}
						active={showsEverything}
						onChoose={setShowsEverything}
					/>
					{/* On a phone the buttons go below the text, as there is no room next to the choice. */}
					<div className="flex flex-wrap gap-2 max-sm:order-last sm:ml-auto">
						{script.options.length > 0 && !showsEverything && (
							<Button type="button" size="sm" variant="outline-primary" className="gap-2" onClick={onChangeCommand}>
								<FiEdit2 aria-hidden="true" />
								{commandParts.length > 0 ? "Change options" : "Pick options"}
							</Button>
						)}
						<CopyButton text={link} label="Copy link" variant="ghost" />
					</div>
					<p className="w-full text-sm wrap-anywhere">
						{showsEverything ? (
							"Every step that this script has, for all options and all answers."
						) : commandParts.length > 0 ? (
							<>
								This is what happens with{" "}
								<code className="font-medium">
									<FlagText text={commandParts.join(" ")} />
								</code>
								.{canAsk && " For the rest, the script asks you."}
							</>
						) : script.interactive ? (
							"You picked no options, so the script asks you what to do."
						) : (
							"This is what happens when you run it without options."
						)}
					</p>
				</div>
				{shownRuns.length > 0 && (
					<XraySummary stepCount={doneCount} fileCount={joinedFiles.length} steps={doneSteps} choice={choice} />
				)}
			</Card>
			{picks && shownRuns.length === 0 && (
				<Notice variant="warning" icon={FiAlertTriangle} title="These options do not go together">
					<p>So nothing of this happens, until you take one of them out of the command:</p>
					<ul className="list-disc space-y-1 pl-4">
						{skippedRuns.map((skippedRun) => (
							<li key={skippedRun.id}>
								{skippedRun.title}. {getOutcome(skippedRun, picks).reason}
							</li>
						))}
					</ul>
				</Notice>
			)}
			<div className="flex flex-wrap items-center gap-x-4 gap-y-2 empty:hidden">
				{shownRuns.length > 1 && (
					<ChoiceButtons
						label="What the script is run for"
						choices={shownRuns.map(({ id, title }) => ({ value: id, name: title }))}
						active={run.id}
						onChoose={setRunId}
					/>
				)}
				{canChooseSystem && (
					<ChoiceButtons
						label="System"
						choices={[
							{ value: null, name: "All systems" },
							...(Object.keys(systemNames) as XraySystem[]).map((name) => ({ value: name, name })),
						]}
						active={system}
						onChoose={setChosenSystem}
					/>
				)}
				{system && <p className="text-sm text-muted-foreground">{systemNames[system]}</p>}
				{/* That a run does not go with the option of another run is clear from the buttons. */}
				<ConditionTags script={script} conditions={{ ...run, notWith: undefined }} />
				{run.when && <p className="text-sm text-muted-foreground">{run.when}</p>}
			</div>
			<div ref={lists} hidden={shownRuns.length === 0} className="min-w-0 scroll-mt-16">
				<Tabs value={list} onValueChange={changeList} className="min-w-0 gap-2!">
					{/* It stays below the header, so the other list and the buttons are always near. */}
					<div className="sticky top-16 z-30 flex items-center justify-between gap-2 bg-background py-2">
						<TabsList aria-label="Lists of the X-ray">
							<TabsTab value="steps" size="sm">
								Steps ({doneCount})
							</TabsTab>
							<TabsTab value="files" size="sm">
								Files ({joinedFiles.length})
							</TabsTab>
						</TabsList>
						<div className="flex shrink-0 gap-1">
							<Button type="button" size="sm" variant="ghost" className="gap-2" onClick={() => openRows(true)}>
								<FiMaximize2 aria-hidden="true" />
								<span className="max-sm:sr-only">Open all</span>
							</Button>
							<Button type="button" size="sm" variant="ghost" className="gap-2" onClick={() => openRows(false)}>
								<FiMinimize2 aria-hidden="true" />
								<span className="max-sm:sr-only">Close all</span>
							</Button>
						</div>
					</div>
					{/* Both lists stay on the page, so open rows and filters are still there after a look at the other list.
					The keys give every run lists of its own, with nothing left from the run before. */}
					<TabsPanel value="steps" keepMounted>
						<div key={run.id} className="flex min-w-0 flex-col gap-3">
							{skippedCount > 0 && (
								<div className="flex flex-wrap items-center gap-x-2 gap-y-1 text-sm text-muted-foreground">
									Your command skips {countWords(skippedCount, "step")}.
									<Button
										type="button"
										size="xs"
										variant="outline-primary"
										aria-expanded={showsSkipped}
										onClick={() => setShowsSkipped(!showsSkipped)}
									>
										{showsSkipped ? "Hide them" : "Show them and why"}
									</Button>
								</div>
							)}
							<XrayRows>
								{showSharedSteps("At the start of every setup script", before)}
								{showSteps(own)}
								{showSharedSteps("At the end of every setup script", after)}
							</XrayRows>
							{otherSystemCount > 0 && (
								<p className="text-sm text-muted-foreground">
									Not shown, as they are only for other systems: {countWords(otherSystemCount, "step")}.
								</p>
							)}
							{skippedRuns.map(({ id, title, onlyWith = [] }) => (
								<div key={id} className="flex flex-wrap items-center gap-x-2 gap-y-1 text-sm text-muted-foreground">
									The script can also do this: {title}.
									<ConditionTags script={script} conditions={{ onlyWith }} />
									<Button
										type="button"
										size="xs"
										variant="outline-primary"
										onClick={() => {
											flushSync(() => {
												setShowsEverything(true);
												setRunId(id);
											});
											goToListStart();
										}}
									>
										Show its steps
									</Button>
								</div>
							))}
						</div>
					</TabsPanel>
					<TabsPanel value="files" keepMounted>
						<div key={run.id} className="flex min-w-0 flex-col gap-3">
							{everyFile.length > joinedFiles.length && (
								<div className="flex flex-wrap items-center gap-x-2 gap-y-1 text-sm text-muted-foreground">
									With other options it also touches {countWords(everyFile.length - joinedFiles.length, "file")}.
									<Button type="button" size="xs" variant="outline-primary" onClick={() => setShowsEverything(true)}>
										Show every file
									</Button>
								</div>
							)}
							<XrayFiles script={script} joinedFiles={joinedFiles} onStep={goToStep} />
						</div>
					</TabsPanel>
				</Tabs>
			</div>
		</div>
	);
}
